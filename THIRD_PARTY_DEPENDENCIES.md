# Third-party dependencies and license notices

Aetherclime 0.5.1 RC1 uses a pinned external CommonLib source tree for its
validated dual-runtime Windows build, plus open-source dependencies resolved
through vcpkg. The tested triplet is `x64-windows-static-md`.

| Package | Validated version / source | License | Acknowledgment |
|---|---|---|---|
| CommonLibSSE NG | [Zzyxz/CommonLibSSE-NG](https://github.com/Zzyxz/CommonLibSSE-NG), commit `d4ee41104c391ac4e19093c97c3a76138bf6b55a`; fork notice identifies vendored CommonLibSSE NG 3.7.0 at `b93280e8` plus changes | MIT | Ryan-rsm-McKenzie and CommonLibSSE-NG/fork contributors |
| nlohmann-json | 3.12.0 (vcpkg) | MIT | Niels Lohmann |
| spdlog | 1.17.0 (vcpkg) | MIT | Gabi Melman and contributors |
| fmt | 12.2.0 (vcpkg) | MIT | Victor Zverovich and contributors |
| rapidcsv | 9.07 (vcpkg) | BSD 3-Clause | Kristofer Berggren |
| xbyak | 7.28 (vcpkg) | BSD-style 3-clause | MITSUNARI Shigeo |

**CommonLib provenance.** The validated 0.5.1 build passes
`-DAETHERCLIME_COMMONLIB_SOURCE_DIR` to CMake, selecting the separately
checked-out fork rather than the older vcpkg CommonLib package. The fork
contains an unused `extern/CommonLibVR` source tree; VR/OpenVR/GLEW are not
part of the tested Aetherclime SSE/AE binary build. If redistributing those
source directories separately, retain their applicable licenses and notices.
See [the pinned runtime build instructions](docs/BUILD_RUNTIME_051.md).
Do not extrapolate this license review to unrelated CommonLib revisions.

**Binary redistribution.** The FOMOD preserves the relevant upstream license
and attribution texts for the linked code in `Documentation/ThirdPartyLicenses/`,
plus its `THIRD_PARTY_NOTICES.md` and CommonLib fork notice. The original
project's MIT license does not supersede dependency licenses.

**Source distribution.** The public Aetherclime source snapshot does not vendor
these dependencies. Reproduce the validated Windows build using the pinned
external CommonLib checkout and the project's documented vcpkg setup.
SKSE64 is a separately installed runtime requirement and is not distributed
in the FOMOD. Skyrim game assets are not covered by Aetherclime's MIT license.
