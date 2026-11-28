# Aetherclime 0.5.1 RC1 - Runtime Build Dependency

Aetherclime 0.5.1 RC1 was validated with:

- Skyrim Special Edition 1.6.1170 / SKSE 2.2.6
- Skyrim Special Edition 1.7.104 / SKSE 2.3.1

## CommonLibSSE-NG V5

The validated build uses:

Repository:
https://github.com/Zzyxz/CommonLibSSE-NG

Pinned commit:
d4ee41104c391ac4e19093c97c3a76138bf6b55a

Clone and check out the dependency:

    git clone https://github.com/Zzyxz/CommonLibSSE-NG.git C:\Dev\CommonLibSSE-NG-V5
    git -C C:\Dev\CommonLibSSE-NG-V5 checkout d4ee41104c391ac4e19093c97c3a76138bf6b55a

When configuring Aetherclime with CMake, supply:

    -DAETHERCLIME_COMMONLIB_SOURCE_DIR=C:/Dev/CommonLibSSE-NG-V5/extern/CommonLibSSE

Use the remaining project build requirements and dependencies
documented in this repository.

The validated Windows build used Visual Studio 2026, CMake,
Ninja, and the x64-windows-static-md vcpkg triplet.

## Validation

- 56 automated regression tests passed.
- External native API consumer: 26/26 checks passed on both runtimes.
- Framework Only and Minimal HUD configurations tested.
- No weather records or game forms modified.

See the bundled third-party licenses and attribution notices.
