using System;
using System.IO;
using System.Linq;
using System.Reflection.Metadata;
using System.Reflection.PortableExecutable;

static string AttributeName(MetadataReader m, CustomAttribute a)
{
    EntityHandle t = a.Constructor.Kind switch
    {
        HandleKind.MemberReference => m.GetMemberReference((MemberReferenceHandle)a.Constructor).Parent,
        HandleKind.MethodDefinition => m.GetMethodDefinition((MethodDefinitionHandle)a.Constructor).GetDeclaringType(),
        _ => default
    };
    return t.Kind switch
    {
        HandleKind.TypeReference => m.GetString(m.GetTypeReference((TypeReferenceHandle)t).Name),
        HandleKind.TypeDefinition => m.GetString(m.GetTypeDefinition((TypeDefinitionHandle)t).Name),
        _ => t.Kind.ToString()
    };
}

var wanted = new[] { "SymbolIcon", "ISymbolIconFactory", "ISelectorFactory", "Selector", "Viewbox", "IViewboxFactory", "LoopingSelectorPanel", "PivotPanel", "XamlControlsResources", "ItemsRepeaterScrollHost" };
foreach (var file in Directory.EnumerateFiles(args[0], "*.winmd", SearchOption.AllDirectories))
{
    using var pe = new PEReader(File.OpenRead(file));
    if (!pe.HasMetadata)
        continue;
    var reader = pe.GetMetadataReader();
    foreach (var handle in reader.TypeDefinitions)
    {
        var type = reader.GetTypeDefinition(handle);
        var name = reader.GetString(type.Name);
        if (!wanted.Contains(name))
            continue;
        Console.WriteLine($"{file}: {reader.GetString(type.Namespace)}.{name}; flags: {type.Attributes}");
        foreach (var ah in type.GetCustomAttributes())
        {
            var a = reader.GetCustomAttribute(ah);
            var attr = AttributeName(reader, a);
            Console.WriteLine($"  {attr}: {Convert.ToHexString(reader.GetBlobBytes(a.Value))}");
            if (attr == "GuidAttribute")
            {
                var b = reader.GetBlobReader(a.Value);
                if (b.ReadUInt16() != 1) throw new InvalidDataException("Invalid attribute prolog");
                var guid = new Guid(b.ReadInt32(), b.ReadInt16(), b.ReadInt16(), b.ReadBytes(8));
                Console.WriteLine($"    GUID: {guid}");
            }
        }
        foreach (var mh in type.GetMethods())
        {
            var method = reader.GetMethodDefinition(mh);
            var parameters = method.GetParameters().Select(p => reader.GetString(reader.GetParameter(p).Name));
            Console.WriteLine($"  Method {reader.GetString(method.Name)}({string.Join(", ", parameters)}): {Convert.ToHexString(reader.GetBlobBytes(method.Signature))}");
        }
    }
}
