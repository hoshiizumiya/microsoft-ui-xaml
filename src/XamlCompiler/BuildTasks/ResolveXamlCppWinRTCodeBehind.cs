// Copyright (c) Microsoft Corporation.
// Licensed under the MIT License. See LICENSE in the project root for license information.

using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.Serialization.Json;
using System.Xml;
using Microsoft.Build.Framework;
using Microsoft.Build.Utilities;

namespace Microsoft.UI.Xaml.Markup.Compiler.Tasks
{
    public sealed class ResolveXamlCppWinRTCodeBehind : Task
    {
        public ITaskItem[] Applications { get; set; } = Array.Empty<ITaskItem>();
        public ITaskItem[] Pages { get; set; } = Array.Empty<ITaskItem>();
        public ITaskItem[] Interfaces { get; set; } = Array.Empty<ITaskItem>();
        public bool UsePagePartitions { get; set; }
        public bool LayoutOnly { get; set; }

        [Required]
        public string ProjectDirectory { get; set; }

        [Output]
        public ITaskItem[] ResolvedApplications { get; set; }

        [Output]
        public ITaskItem[] ResolvedPages { get; set; }

        public override bool Execute()
        {
            var modulesByXaml = new Dictionary<string, List<ITaskItem>>(StringComparer.OrdinalIgnoreCase);
            foreach (var source in Interfaces)
            {
                var dependentUpon = source.GetMetadata("DependentUpon");
                if (String.IsNullOrWhiteSpace(dependentUpon))
                {
                    continue;
                }

                var directory = Path.GetDirectoryName(dependentUpon);
                if (String.IsNullOrEmpty(directory))
                {
                    directory = Path.GetDirectoryName(source.GetMetadata("FullPath"));
                }
                var xaml = Path.GetFullPath(Path.Combine(ProjectDirectory, directory, Path.GetFileName(dependentUpon)));
                if (!modulesByXaml.TryGetValue(xaml, out var modules))
                {
                    modules = new List<ITaskItem>();
                    modulesByXaml.Add(xaml, modules);
                }
                modules.Add(source);
            }

            ITaskItem resolve(ITaskItem xaml, bool usePartition)
            {
                var result = new TaskItem(xaml);
                if (modulesByXaml.TryGetValue(xaml.GetMetadata("FullPath"), out var modules))
                {
                    if (usePartition)
                    {
                        result.SetMetadata("_XamlUseCodeBehindPartition", "true");
                    }
                    if (LayoutOnly)
                    {
                        return result;
                    }

                    var primaryModuleNames = modules.Select(GetModuleName)
                        .Where(name => !String.IsNullOrEmpty(name) && !name.Contains(":"))
                        .Distinct(StringComparer.Ordinal)
                        .ToArray();
                    if (primaryModuleNames.Length == 1)
                    {
                        result.SetMetadata("_XamlImplementationModule", primaryModuleNames[0]);
                    }
                    else
                    {
                        Log.LogError("Expected one primary C++ module interface associated with '{0}', but found {1}.",
                            xaml.ItemSpec, primaryModuleNames.Length);
                    }
                }
                return result;
            }

            ResolvedApplications = Applications.Select(app => resolve(app, false)).ToArray();
            ResolvedPages = Pages.Select(page => resolve(page, UsePagePartitions)).ToArray();
            return !Log.HasLoggedErrors;
        }

        private string GetModuleName(ITaskItem source)
        {
            var report = source.GetMetadata("SourceDependenciesFile");
            if (String.IsNullOrEmpty(report))
            {
                return null;
            }

            var path = Path.GetFullPath(Path.Combine(ProjectDirectory, report));
            try
            {
                using (var stream = File.OpenRead(path))
                using (var reader = JsonReaderWriterFactory.CreateJsonReader(stream, XmlDictionaryReaderQuotas.Max))
                {
                    var document = new XmlDocument();
                    document.Load(reader);
                    var reportedSource = document.SelectSingleNode("/root/Data/Source")?.InnerText;
                    if (String.IsNullOrEmpty(reportedSource) ||
                        !String.Equals(Path.GetFullPath(Path.Combine(ProjectDirectory, reportedSource)),
                            source.GetMetadata("FullPath"), StringComparison.OrdinalIgnoreCase))
                    {
                        Log.LogError("The C++ module dependency report '{0}' does not describe '{1}'.", path, source.ItemSpec);
                        return null;
                    }
                    return document.SelectSingleNode("/root/Data/ProvidedModule")?.InnerText;
                }
            }
            catch (Exception error) when (error is IOException || error is XmlException)
            {
                Log.LogError("Could not read the C++ module dependency report for '{0}': {1}", source.ItemSpec, error.Message);
                return null;
            }
        }
    }
}
