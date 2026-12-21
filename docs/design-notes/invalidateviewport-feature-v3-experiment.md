# Same-name viewport API experiment

Isolated from #12056. Restores the original protected declaration and adds the public method to the existing experimental feature version. T4 regenerates the actual class IDL and checks exact old declarations and feature-conditioned QI. The MIDL experiment is a probe built from the generated signatures with the real FeatureFlags.h and mdmerge public-metadata options. It compiles baseline, preview and stable WinMD, compares probe IIDs/vtable declarations, tests latest stable NuGet projections and records independent checks even on failure. Artifacts include generated IDL, WinMD and logs.

The probe does not establish the actual Microsoft.UI.Xaml product WinMD GUID values or unrecompiled-app runtime compatibility. Full product metadata builds and runtime tests are still needed. No automated push to the PR or generated-output commit.
