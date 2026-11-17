Selected files from https://github.com/taurusxin/ncmdump at
4ede4cee1bad35bbf28a7b5524feeca0422a4feb, under the accompanying MIT license.

`aes.cpp`, `aes.h` and ../third-party/cjson/{cJSON.cpp,cJSON.h} come from
src/utils and src/include. cJSON is a general dependency shared by independent
media-source and Windows association components; its license is in each file.
One local correction in aes.cpp removes the redundant assignment in
`pre_w[0] = pre_w[0] ^= ...`, avoiding an unsequenced-operation compiler warning.
The NCM envelope/key schedule in ../media-source.cpp
is adapted from upstream src/ncmcrypt.cpp. Original file-output code and TagLib
dependency are not used: the adapter exposes a seekable virtual media resource.
