#!/bin/sh
# Builds BRENE-<version>.zip from module/. Usage: ./build.sh
# With ANDROID_NDK_HOME set, tools/propserial is rebuilt from src/propserial first.
set -e
cd "$(dirname "$0")"
if [ -n "${ANDROID_NDK_HOME}" ]; then
	"$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android29-clang" \
		-O2 -Wall -Werror -s -o module/tools/propserial src/propserial/propserial.c
fi
v=$(sed -n 's/^version=//p' module/module.prop)
out="$PWD/BRENE-$v.zip"
rm -f "$out"
python3 - "$out" <<'PY'
import os, sys, zipfile
out = sys.argv[1]
with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as z:
    for root, dirs, files in os.walk('module'):
        dirs.sort()
        for f in sorted(files):
            p = os.path.join(root, f)
            info = zipfile.ZipInfo(os.path.relpath(p, 'module'), (2025, 1, 1, 0, 0, 0))
            mode = 0o755 if (f.endswith('.sh') or os.access(p, os.X_OK)) else 0o644
            info.external_attr = (0o100000 | mode) << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            with open(p, 'rb') as fh:
                z.writestr(info, fh.read())
PY
echo "$out"
