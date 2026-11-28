// Experimental Address Library V5-compatible metadata for Skyrim AE 1.7.104.
// Only compiled when AETHERCLIME_COMMONLIB_SOURCE_DIR selects the MIT fork.
// 0.5.1 RC1: supports Address Library V5 and legacy format mappings.
#include <RE/Skyrim.h>
#include <SKSE/SKSE.h>

extern "C" __declspec(dllexport) constinit auto SKSEPlugin_Version = []() {
    SKSE::PluginVersionData version;
    version.PluginVersion(REL::Version{ 0, 5, 1, 0 });
    version.PluginName("Aetherclime");
    version.AuthorName("Aetherclime contributors");
    version.UsesAddressLibrary();
    version.UsesAddressLibraryV5();
    version.UsesNoStructs();
    return version;
}();
