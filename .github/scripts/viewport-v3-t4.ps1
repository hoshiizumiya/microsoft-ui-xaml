# CI only: compile the same Sources.targets used by the instant compiler and run
# the repository's checked-in preprocessed T4 templates. No local codegen required.
$ErrorActionPreference = 'Stop'
$repo = (Get-Location).Path
$root = Join-Path $repo 'dxaml/xcp/tools/XCPTypesAutoGen'
$out = Join-Path $repo 'artifacts/viewport'
$bin = Join-Path $out 'bin'
New-Item -ItemType Directory -Force $bin | Out-Null
$vswhere = "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe"
$vs = & $vswhere -latest -products '*' -property installationPath
$csc = Join-Path $vs 'MSBuild/Current/Bin/Roslyn/csc.exe'
$framework = "$env:WINDIR/Microsoft.NET/Framework/v4.0.30319"

function Compile-Model([string]$folder, [string]$targets, [string]$name, [string[]]$references, [string]$kind = 'library') {
    $dir = Join-Path $root $folder
    [xml]$items = Get-Content (Join-Path $dir $targets)
    $sources = @($items.Project.ItemGroup.CompileFiles | ForEach-Object { Join-Path $dir $_.Include })
    $args = @('/nologo', '/platform:x86', "/target:$kind", '/nowarn:0067,0628,0436', "/out:$bin/$name")
    $args += @('mscorlib.dll', 'System.dll', 'System.Core.dll', 'Microsoft.CSharp.dll') | ForEach-Object { "/reference:$framework/$_" }
    $args += $references | ForEach-Object { "/reference:$bin/$_" }
    $rsp = Join-Path $bin "$name.rsp"
    ($args + $sources | ForEach-Object { '"' + $_ + '"' }) | Set-Content $rsp
    & $csc /noconfig "@$rsp"
    if ($LASTEXITCODE) { throw "Compiling $name failed: $LASTEXITCODE" }
}

Compile-Model 'OM' 'OM.Sources.targets' 'XamlGen.OM.dll' @()
Compile-Model 'XamlOM' 'XamlOM.Sources.targets' 'XamlOM.Instant.dll' @('XamlGen.OM.dll')
foreach ($module in @(@('AutoSuggestBox', 'AutoSuggestBox'), @('Controls', 'Controls'), @('ExtendedCore', 'ExCore'), @('Phone', 'Phone'))) {
    Compile-Model "Modules/$($module[0])" "XamlOM.$($module[1]).Sources.targets" "XamlOM.$($module[1]).Instant.dll" @('XamlGen.OM.dll', 'XamlOM.Instant.dll')
}
Compile-Model 'XamlGen' 'XamlGen.Sources.targets' 'XamlGen.exe' @('XamlGen.OM.dll') 'exe'
& "$bin/XamlGen.exe" -XbfGeneration full -i "$root/XamlGen" -o "$out/core" -a XamlOM.Instant.dll -a XamlOM.ExCore.Instant.dll -a XamlOM.AutoSuggestBox.Instant.dll -a XamlOM.Controls.Instant.dll
if ($LASTEXITCODE) { throw 'Core T4 generation failed' }
& "$bin/XamlGen.exe" -XbfGeneration full -i "$root/XamlGen" -o "$out/phone" -e Phone -a XamlOM.Instant.dll -a XamlOM.Phone.Instant.dll
if ($LASTEXITCODE) { throw 'Phone T4 generation failed' }


$idl = Get-Content "$out/core/microsoft.ui.xaml.coretypes.idl" -Raw
$class = [regex]::Match($idl, '(?s)unsealed runtimeclass FrameworkElement\s*:.*?\n    };').Value
$pattern = '(?s)\[contract\(Microsoft.UI.Xaml.WinUIContract, 12\)\]\s*\[feature\(Feature_ExperimentalApi\)\]\s*\[interface_name\("Microsoft.UI.Xaml.IFrameworkElementFeature_ExperimentalApi"\)\]\s*\{(?<members>.*?)\}'
$feature = [regex]::Match($class, $pattern)
if (!$feature.Success -or $feature.Groups['members'].Value -notmatch '\[method_name\("InvalidateViewportPublic"\)\]\s*void InvalidateViewport\(\);') { throw 'Missing gated public member' }
if ($class -notmatch '(?m)^\s*protected void InvalidateViewport\(\);' -or $class -match 'InvalidateViewportProtected|IFrameworkElement2') { throw 'Protected projection changed or ungated version remains' }
$baseline = git show '895a8a7c0bf4b7946d401dabddf93f8bf9d002c1:dxaml/xcp/dxaml/idl/winrt/core/microsoft.ui.xaml.coretypes.idl'
if ($LASTEXITCODE) { throw 'Baseline IDL unavailable' }
$oldClass = [regex]::Match(($baseline -join [Environment]::NewLine), '(?s)unsealed runtimeclass FrameworkElement\s*:.*?\n    };').Value
$withoutNew = [regex]::Replace($class, '(?m)^[ \t]*\[method_name\("InvalidateViewportPublic"\)\]\s*void InvalidateViewport\(\);[ \t]*\r?\n', '')
$normalize = { param($v) (($v -split '\r?\n') | ForEach-Object { $_.Trim() } | Where-Object { $_ }) -join [Environment]::NewLine }
$oldClass | Set-Content "$out/FrameworkElement-baseline.idl"
$class | Set-Content "$out/FrameworkElement-candidate.idl"
if ((& $normalize $withoutNew) -cne (& $normalize $oldClass)) { throw 'Unexpected FrameworkElement IDL changes beyond the new member' }
$header = Get-Content "$out/core/FrameworkClasses/FrameworkElement.g.h" -Raw
$body = Get-Content "$out/core/FrameworkClasses/FrameworkElement.g.cpp" -Raw
foreach ($interface in @('IFrameworkElement','IFrameworkElementProtected','IFrameworkElementFeature_ExperimentalApi')) {
    if ($header -notmatch "ABI::Microsoft::UI::Xaml::$interface\b" -or $body -notmatch "__uuidof\(ABI::Microsoft::UI::Xaml::$interface\)") { throw "Missing interface or QI: $interface" }
}
if ($body -notmatch '(?s)#if WI_IS_FEATURE_PRESENT\(Feature_ExperimentalApi\)\s*else if \(InlineIsEqualGUID\(iid, __uuidof\(ABI::Microsoft::UI::Xaml::IFrameworkElementFeature_ExperimentalApi\)\) && Feature_ExperimentalApi::IsEnabled\(\)\)') { throw 'Missing experimental QI gate' }
if ($body -notmatch '->InvalidateViewportImpl\(\)' -or $body -notmatch '->InvalidateViewportPublicImpl\(\)') { throw 'Missing forwarding stubs' }
'T4, exact shipped IDL preservation, feature QI passed' | Tee-Object "$out/t4-result.txt"
