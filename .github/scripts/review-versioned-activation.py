# Apply source-model changes only; generated files are produced by runcodegen.cmd.
import pathlib
import re
import subprocess
import sys

root = pathlib.Path("dxaml/xcp/tools/XCPTypesAutoGen")
type_name = sys.argv[1]
preserve = sys.argv[2].lower() == "true"

def read(path):
    raw = path.read_bytes()
    return raw.decode("utf-8-sig").replace("\r\n", "\n"), raw.startswith(b"\xef\xbb\xbf"), b"\r\n" in raw

def write(path, text, bom, crlf):
    if crlf:
        text = text.replace("\n", "\r\n")
    path.write_bytes((b"\xef\xbb\xbf" if bom else b"") + text.encode("utf-8"))

def edit(path, pairs):
    text, bom, crlf = read(path)
    for old, new in pairs:
        if text.count(old) != 1:
            raise RuntimeError(f"{path}: expected exactly one source match: {old[:100]}")
        text = text.replace(old, new)
    write(path, text, bom, crlf)

# Restrict the generator change to types explicitly adding composable activation.
# A projection containing only the new ctor must not manufacture a new instance interface.
edit(root / "OM/Idl/IdlClassInfo.cs", [
    ("        public bool IsComposable\n", "        // Version which first introduces composable activation; zero retains the existing behavior.\n        public int ComposableActivationVersion { get; set; }\n\n        public bool PreserveDefaultActivation { get; set; }\n\n        public bool IsComposable\n"),
    ("                bool canBeComposable = (!_owner.IsVersionProjection || (_owner.Version == InitialVersion));", "                int firstComposableVersion = ComposableActivationVersion == 0 ? InitialVersion : ComposableActivationVersion;\n                bool canBeComposable = (!_owner.IsVersionProjection || (_owner.Version == firstComposableVersion));"),
    ("                                || IsComposable\n                                || IsActivatable", "                                || (ComposableActivationVersion == 0 || _owner.Version == InitialVersion) && (IsComposable || IsActivatable)"),
])
edit(root / "XamlOM/Builders/Platform.cs", [
    ("        public Type ContractType\n", "        // Opt-in for a previously sealed runtime class receiving a composable constructor.\n        public bool IntroducesComposableActivation { get; set; }\n\n        public bool PreserveDefaultActivation { get; set; }\n\n        public Type ContractType\n"),
    ("            // Create version objects that will hold projection information for just this specific version.", "            if (IntroducesComposableActivation)\n            {\n                if (Version <= 1 || definition.IdlClassInfo.ComposableActivationVersion != 0)\n                {\n                    throw new InvalidOperationException(\"Composable activation must be introduced once in a new version.\");\n                }\n                definition.IdlClassInfo.ComposableActivationVersion = Version;\n                definition.IdlClassInfo.PreserveDefaultActivation = PreserveDefaultActivation;\n            }\n\n            // Create version objects that will hold projection information for just this specific version."),
])
if preserve:
    edit(root / "OM/ClassDefinition.cs", [
        ("                return !IdlClassInfo.IsComposable &&\n                        !HasCustomConstructors &&\n                        !Constructors.Any(c => c.Modifier == Modifier.Internal);",
         "                return IdlClassInfo.PreserveDefaultActivation ||\n                       (!IdlClassInfo.IsComposable &&\n                        !HasCustomConstructors &&\n                        !Constructors.Any(c => c.Modifier == Modifier.Internal));"),
    ])

pattern = re.compile(r"(?m)^(?P<indent>[ \t]+)(?:public|internal)\s+(?:abstract\s+|partial\s+)*class\s+" + re.escape(type_name) + r"\b")
found = []
for path in list((root / "XamlOM/Model").rglob("*.cs")) + list((root / "Modules").rglob("*.cs")):
    text, bom, crlf = read(path)
    for match in pattern.finditer(text):
        found.append((path, text, bom, crlf, match))
if len(found) != 1:
    raise RuntimeError(f"Expected exactly one model for {type_name}, got {[str(x[0]) for x in found]}")
path, text, bom, crlf, match = found[0]
indent = match.group("indent")
opening = text.index("{", match.end())
end_match = re.search(r"(?m)^" + re.escape(indent) + r"}\s*$", text[opening+1:])
if not end_match:
    raise RuntimeError(f"Cannot find class closing brace: {type_name}")
end = opening + 1 + end_match.start()
body = text[opening+1:end]
ctor = re.compile(r"(?m)^" + re.escape(indent + "    ") + r"(public|protected|internal)\s+" + re.escape(type_name) + r"\s*\(\s*\)")
ctors = list(ctor.finditer(body))
if len(ctors) > 1:
    raise RuntimeError(f"Multiple parameterless constructors for {type_name}")
attrs_start = match.start()
while attrs_start:
    prior_end = attrs_start - 1
    prior_start = text.rfind("\n", 0, prior_end) + 1
    line = text[prior_start:prior_end]
    if not line.startswith(indent + "["):
        break
    attrs_start = prior_start
attrs = text[attrs_start:match.start()]
versions = [1] + [int(v) for v in re.findall(r"\[Platform\((\d+)\s*,", attrs)]
version = max(versions) + 1
if not re.search(r"\[Platform\((?:1\s*,\s*)?typeof\((?:Microsoft\.UI\.Xaml\.)?WinUIContract\),", attrs):
    # Existing defaults map to WinUIContract 1. Explicitly retain that initial version.
    if re.search(r"\[Platform\((?:1\s*,\s*)?typeof\(", attrs):
        raise RuntimeError("Unexpected initial contract: " + attrs)
    attrs += indent + "[Platform(typeof(WinUIContract), 1)]\n"
option = ", PreserveDefaultActivation = true" if preserve else ""
attrs += indent + f"[Platform({version}, typeof(WinUIContract), WinUIContract.Experimental, IntroducesComposableActivation = true{option})]\n"
member_indent = indent + "    "
if ctors:
    pos = ctors[0].start()
    if re.search(r"\[Version\(", body[max(0,pos-120):pos]):
        raise RuntimeError(f"Existing constructor already versioned: {type_name}")
    body = body[:pos] + member_indent + f"[Version({version})]\n" + body[pos:]
else:
    if re.search(r"\b" + re.escape(type_name) + r"\s*\(", body):
        raise RuntimeError(f"Unexpected non-default constructor in {type_name}")
    body = "\n" + member_indent + f"[Version({version})]\n" + member_indent + f"public {type_name}() {{ }}\n" + body
text = text[:attrs_start] + attrs + text[match.start():opening+1] + body + text[end:]
write(path, text, bom, crlf)
print(f"{type_name}: model={path} version={version}, preserve old default activation={preserve}")

# The existing handwritten aggregation test QIs the newly introduced interface.
# Update that test to the actual version-specific name, leaving generated files alone.
test = pathlib.Path("dxaml/test/native/external/controls/general/GeneralIntegrationTests.cpp")
if test.exists():
    source, bom, crlf = read(test)
    old = f"I{type_name}Factory"
    new = f"{old}{version}"
    source_updated, count = re.subn(r"\b" + re.escape(old) + r"\b", new, source)
    if count:
        write(test, source_updated, bom, crlf)
        print(f"Updated {count} handwritten factory references: {old} => {new}")
