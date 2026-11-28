#!/bin/sh
# 安装 CarLife 全屏皮肤补丁（在车机上以 root 执行）
#
#   sh apply.sh
#
# 安全约束：
#   1. 先用 patch-manifest.env 校验待安装 jar 的 SHA-256/大小；
#   2. 再校验当前车机 viewhandler.jar 就是 manifest 记录的基线；
#   3. 备份按基线 SHA 命名并校验；旧版无哈希备份会在校验通过后迁移，
#      不匹配则拒绝并给出恢复说明；
#   4. 临时文件 + 校验 + 原子 rename，避免截断运行中 JVM 读取的旧 jar。
set -e
BASE=/lge/app_rw/hmi-carlife-full
SRC="$BASE/viewhandler.carlife1366x700.jar"
MAN="$BASE/patch-manifest.env"
DST=/vw/hmi/Resources/skin1/viewhandler.jar

fail() { echo "ERROR: $*" >&2; exit 1; }
sha_of() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }

[ -f "$SRC" ] || fail "missing patched jar: $SRC"
[ -f "$MAN" ] || fail "missing manifest: $MAN"
[ -f "$DST" ] || fail "missing target: $DST"
. "$MAN" || fail "cannot read manifest: $MAN"

for v in BASELINE_SHA256 PATCHED_SHA256; do
    eval "val=\${$v:-}"
    [ ${#val} -eq 64 ] || fail "manifest $v is missing or not 64 hex chars"
    case "$val" in *[!0-9a-f]*) fail "manifest $v is not lowercase hex";; esac
done
for v in BASELINE_BYTES PATCHED_BYTES; do
    eval "val=\${$v:-}"
    case "$val" in ''|*[!0-9]*) fail "manifest $v is missing or not numeric";; esac
done

src_sha=$(sha_of "$SRC")
src_size=$(wc -c < "$SRC" | tr -d '[:space:]')
[ "$src_sha" = "$PATCHED_SHA256" ] || fail "patched jar sha256 mismatch: $src_sha (expected $PATCHED_SHA256)"
[ "$src_size" = "$PATCHED_BYTES" ] || fail "patched jar size mismatch: $src_size (expected $PATCHED_BYTES)"

cur_sha=$(sha_of "$DST")
cur_size=$(wc -c < "$DST" | tr -d '[:space:]')
BAK="$BASE/viewhandler.jar.orig.$BASELINE_SHA256"
LEGACY="$BASE/viewhandler.jar.orig"

if [ "$cur_sha" = "$PATCHED_SHA256" ] && [ "$cur_size" = "$PATCHED_BYTES" ]; then
    echo "ALREADY_PATCHED dst_sha256=$cur_sha"
    if [ -f "$BAK" ]; then
        [ "$(sha_of "$BAK")" = "$BASELINE_SHA256" ] || \
            fail "backup does not match baseline: $BAK; refusing. Restore the original jar from a firmware image or a known-good copy."
        echo "BACKUP_PRESENT $BAK"
        exit 0
    fi
    if [ -f "$LEGACY" ]; then
        legacy_sha=$(sha_of "$LEGACY")
        [ "$legacy_sha" = "$BASELINE_SHA256" ] || \
            fail "legacy backup $LEGACY (sha256 $legacy_sha) does not match baseline $BASELINE_SHA256; refusing to use it. Keep it, and restore the original jar from a firmware image or a known-good copy."
        TMP="$BAK.tmp.$$"
        cp -p "$LEGACY" "$TMP"
        [ "$(sha_of "$TMP")" = "$BASELINE_SHA256" ] || { rm -f "$TMP"; fail "legacy backup migration verification failed"; }
        mv "$TMP" "$BAK"
        sync
        echo "BACKUP_MIGRATED $LEGACY -> $BAK"
        exit 0
    fi
    fail "patch already installed but no usable backup ($BAK). Obtain the baseline jar (sha256 $BASELINE_SHA256) from a firmware image or a known-good copy, place it at $BAK, then retry."
fi

[ "$cur_sha" = "$BASELINE_SHA256" ] || fail "current jar is not the expected baseline (OTA or wrong file): $cur_sha (expected $BASELINE_SHA256)"
[ "$cur_size" = "$BASELINE_BYTES" ] || fail "current jar size mismatch: $cur_size (expected $BASELINE_BYTES)"

if [ -f "$BAK" ]; then
    [ "$(sha_of "$BAK")" = "$BASELINE_SHA256" ] || fail "existing backup does not match baseline: $BAK"
    echo "BACKUP_REUSED $BAK"
else
    TMP="$BAK.tmp.$$"
    cp -p "$DST" "$TMP"
    [ "$(sha_of "$TMP")" = "$BASELINE_SHA256" ] || { rm -f "$TMP"; fail "backup verification failed"; }
    mv "$TMP" "$BAK"
    sync
    echo "BACKUP_CREATED $BAK"
fi

TMP="$DST.carlife-new.$$"
cp -p "$DST" "$TMP"
cat "$SRC" > "$TMP"
new_sha=$(sha_of "$TMP")
[ "$new_sha" = "$PATCHED_SHA256" ] || { rm -f "$TMP"; fail "written jar verification failed"; }
mv "$TMP" "$DST"
sync

echo "APPLIED dst_sha256=$new_sha"
echo "REBOOT_REQUIRED"
