
$ErrorActionPreference = 'Stop'
$repo = (Get-Location).Path
$out = Join-Path $repo 'artifacts/viewport'
$probe = Join-Path $out 'probe'
New-Item -ItemType Directory -Force $probe | Out-Null
$protectedMethod = 'protected void InvalidateViewport();'
$publicMethod = '[method_name("InvalidateViewportPublic")] void InvalidateViewport();'
$sdk = (Join-Path ([Environment]::GetEnvironmentVariable('ProgramFiles(x86)')) 'Windows Kits/10')
$sdkVersion = (Get-ChildItem "$sdk/Include" -Directory | Where-Object Name -match '^10\.' | Sort-Object Name -Descending | Select-Object -First 1).Name
$sdkBin = "$sdk/bin/$sdkVersion/x64"
$metadata = "$sdk/UnionMetadata/$sdkVersion"
$flags = "$repo/dxaml/xcp/inc"
function Latest([string]$id) {
    $versions = (Invoke-RestMethod "https://api.nuget.org/v3-flatcontainer/$($id.ToLowerInvariant())/index.json").versions
    $version = $versions | Where-Object { $_ -notmatch '-' } | Select-Object -Last 1
    if (!$version) { throw "No stable version for $id" }
    return $version
}
$cppVersion = Latest 'Microsoft.Windows.CppWinRT'
$csVersion = Latest 'Microsoft.Windows.CsWinRT'
@{ sdk=$sdkVersion; cppwinrt=$cppVersion; cswinrt=$csVersion } | ConvertTo-Json | Set-Content "$out/tool-versions.json"
Get-Content "$out/tool-versions.json"
Invoke-WebRequest "https://api.nuget.org/v3-flatcontainer/microsoft.windows.cppwinrt/$cppVersion/microsoft.windows.cppwinrt.$cppVersion.nupkg" -OutFile "$probe/cppwinrt.zip"
Expand-Archive "$probe/cppwinrt.zip" "$probe/cppwinrt-package" -Force
$cpp = Get-ChildItem "$probe/cppwinrt-package" -Recurse -Filter cppwinrt.exe | Select-Object -First 1 -ExpandProperty FullName
if (!$cpp) { throw 'cppwinrt.exe missing' }
$sdkProjection = Join-Path $env:RUNNER_TEMP 'viewport-v3-sdk-projection'
$results = [ordered]@{}
function Check([string]$name, [scriptblock]$action) {
    Write-Host ">>> $name"
    try { & $action; $results[$name] = 'PASS' }
    catch { $results[$name] = "FAIL: $($_.Exception.Message)"; Write-Host $results[$name] }
    $results | ConvertTo-Json | Set-Content "$out/probe-results.json"
}
function Native([string]$exe, [string[]]$arguments, [string]$log) {
    & $exe @arguments 2>&1 | Tee-Object $log | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "$exe exited $LASTEXITCODE; see $log" }
}
Native $cpp @('-input','sdk','-output',$sdkProjection,'-base') "$out/cppwinrt-sdk.log"
foreach ($kind in @('baseline','preview','stable')) {
    $dir = "$probe/$kind"
    New-Item -ItemType Directory -Force "$dir/raw","$dir/public" | Out-Null
    $new = if ($kind -eq 'baseline') { '' } else { $publicMethod }
    $protectedMethod = if ($kind -eq 'baseline') { 'protected void InvalidateViewport();' } else { '[method_name("InvalidateViewport")] protected void InvalidateViewportProtected();' }
    @"
#include <FeatureFlags.h>
import "inspectable.idl";
namespace ViewportProbe
{
    [contractversion(12)] apicontract ProbeContract {};
    [contract(ViewportProbe.ProbeContract, 1)]
    [constructor_name("ViewportProbe.IFrameworkElementFactory")]
    unsealed runtimeclass FrameworkElement
    {
        [method_name("CreateInstance")] protected FrameworkElement();
        void ExistingMethod();
        $protectedMethod
        [contract(ViewportProbe.ProbeContract, 12)]
        [feature(Feature_ExperimentalApi)]
        [interface_name("ViewportProbe.IFrameworkElementFeature_ExperimentalApi")]
        {
            void ExistingExperimentalMethod();
            $new
        }
    };
}
"@ | Set-Content "$dir/ViewportProbe.idl"
    Check "$kind MIDL" {
        $midlArgs = @('/winrt','/nomidl','/env','x64','/I',"$sdk/Include/$sdkVersion/um",'/I',"$sdk/Include/$sdkVersion/shared",'/I',"$sdk/Include/$sdkVersion/winrt",'/I',$flags,'/metadata_dir',$metadata,'/out',"$dir/raw",'/winmd',"$dir/raw/ViewportProbe.winmd")
        if ($kind -ne 'stable') { $midlArgs += @('/D','MUX_PRERELEASE') }
        Push-Location $dir
        try { Native "$sdkBin/midl.exe" ($midlArgs + 'ViewportProbe.idl') "$dir/midl.log" } finally { Pop-Location }
    }
    Check "$kind public WinMD (mdmerge)" {
        Native "$sdkBin/mdmerge.exe" @('-metadata_dir',$metadata,'-i',"$dir/raw/ViewportProbe.winmd",'-o',"$dir/public",'-partial','-createPublicMetadata','-transformExperimental:transform') "$dir/mdmerge.log"
        if (!(Test-Path "$dir/public/ViewportProbe.winmd")) { throw 'Public WinMD not found' }
    }
    Check "$kind C++/WinRT generation" {
        Native $cpp @('-input',"$dir/public/ViewportProbe.winmd",'-reference','sdk','-output',"$dir/include") "$dir/cppwinrt.log"
    }
    Check "$kind C++/WinRT explicit old interface consumer" {
        $h = Get-Content "$dir/include/winrt/impl/ViewportProbe.0.h" -Raw
        if ($kind -eq 'stable' -and $h -match 'IFrameworkElementFeature_ExperimentalApi|InvalidateViewportPublic') { throw 'Experimental API leaked into stable metadata' }
        if ($kind -eq 'preview' -and $h -notmatch 'InvalidateViewportPublic') { throw 'Public ABI member missing in preview' }
        if ($kind -eq 'baseline' -and $h -match 'InvalidateViewportPublic') { throw 'Public method in baseline' }
        $source = @'
#include <winrt/ViewportProbe.h>
void old_interface_call(winrt::ViewportProbe::FrameworkElement const& element)
{
    element.as<winrt::ViewportProbe::IFrameworkElementProtected>().InvalidateViewport();
}
'@

        $source | Set-Content "$dir/consumer.cpp"
        Native 'cl.exe' @('/nologo','/c','/std:c++20','/EHsc',"/I$dir/include","/I$sdkProjection","/Fo$dir/consumer.obj","$dir/consumer.cpp") "$dir/consumer.log"
    }
}
foreach ($kind in @('baseline','preview','stable')) {
    Check "$kind C++/WinRT old derived consumer" {
        $dir = "$probe/$kind"
        @'
#include <winrt/ViewportProbe.h>
struct Derived : winrt::ViewportProbe::FrameworkElement
{
    void OldCall() { InvalidateViewport(); }
};
'@ | Set-Content "$dir/derived.cpp"
        Native 'cl.exe' @('/nologo','/c','/std:c++20','/EHsc',"/I$dir/include","/I$sdkProjection","/Fo$dir/derived.obj","$dir/derived.cpp") "$dir/derived.log"
    }
}
foreach ($kind in @('preview','stable')) {
    Check "$kind old interface IID and vtable" {
        $before = Get-Content "$probe/baseline/include/winrt/impl/ViewportProbe.0.h" -Raw
        $after = Get-Content "$probe/$kind/include/winrt/impl/ViewportProbe.0.h" -Raw
        $report = @()
        foreach ($interface in @('IFrameworkElement','IFrameworkElementProtected','IFrameworkElementFactory')) {
            foreach ($definition in @('guid_v','abi')) {
                $prefix = if ($definition -eq 'guid_v') { 'guid guid_v' } else { 'struct abi' }
                $pattern = '(?s)' + $prefix + '<winrt::ViewportProbe::' + $interface + '>\s*\{.*?\};'
                $old = [regex]::Match($before,$pattern).Value
                $new = [regex]::Match($after,$pattern).Value
                $report += "$interface $definition : equal=$($old -ceq $new) old=$old new=$new"
                if (!$old -or !$new -or $old -cne $new) { $report | Set-Content "$probe/$kind/abi-comparison.txt"; throw "Missing/changed $definition for $interface" }
            }
        }
        $report | Set-Content "$probe/$kind/abi-comparison.txt"
        $report | Write-Host
    }
}
foreach ($kind in @('baseline','preview','stable')) {
    Check "$kind C#/WinRT projection and consumer" {
        $dir = "$probe/$kind"
        $project = Join-Path $env:RUNNER_TEMP "viewport-v3-$kind"
        New-Item -ItemType Directory -Force $project | Out-Null
        $winmd = "$dir/public/ViewportProbe.winmd"
        $generated = "$dir/csharp-generated/"
        @"
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net8.0-windows10.0.19041.0</TargetFramework>
    <AllowUnsafeBlocks>true</AllowUnsafeBlocks>
    <CsWinRTIncludes>ViewportProbe</CsWinRTIncludes>
    <CsWinRTWindowsMetadata>sdk</CsWinRTWindowsMetadata>
    <CsWinRTGeneratedFilesDir>$generated</CsWinRTGeneratedFilesDir>
    <CsWinRTMessageImportance>high</CsWinRTMessageImportance>
  </PropertyGroup>
  <ItemGroup>
    <PackageReference Include="Microsoft.Windows.CsWinRT" Version="$csVersion" />
    <CsWinRTInputs Include="$winmd" />
  </ItemGroup>
</Project>
"@ | Set-Content "$project/ViewportConsumer.csproj"
        @'
<configuration><packageSources><clear /><add key="nuget.org" value="https://api.nuget.org/v3/index.json" /></packageSources></configuration>
'@ | Set-Content "$project/NuGet.Config"
        $source = @'
public class Derived : ViewportProbe.FrameworkElement
{
    public void OldCall() => InvalidateViewport();
}
'@
        if ($kind -eq 'preview') { $source += [Environment]::NewLine + 'public static class Consumer { public static void Call(ViewportProbe.FrameworkElement e) => e.InvalidateViewport(); }' }
        $source | Set-Content "$project/ViewportConsumer.cs"
        Push-Location $project
        try { Native 'dotnet' @('build','ViewportConsumer.csproj','--configuration','Release','--nologo') "$dir/csharp.log" } finally { Pop-Location }
    }
}
$results | ConvertTo-Json | Write-Host
if ($results.Values -match '^FAIL') { throw 'Independent checks failed; see probe-results.json' }
