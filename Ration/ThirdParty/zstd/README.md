# zstd decoder

The decoder half of [Zstandard](https://github.com/facebook/zstd) 1.6.0
(commit 916e8e70b33317d469a41ee837e47317807815c8), as the single file its own
script builds, unmodified. Codex compresses its older session logs with zstd and
macOS has no decoder for it.

To update: check out the release tag, then

    python3 build/single_file_libs/combine.py -r lib -x legacy/zstd_legacy.h \
        -o zstddeclib.c build/single_file_libs/zstddeclib-in.c

and copy `zstddeclib.c`, `lib/zstd.h`, `lib/zstd_errors.h` and `LICENSE`
(as `zstd-license.txt`, which ships in the app).
