#!/bin/sh
# 回滚 CarLife 全屏皮肤补丁（在车机上以 root 执行）
#
#   sh rollback.sh
#
# 只恢复与 manifest 基线对应的备份；旧版无哈希备份（viewhandler.jar.orig）
# 会在校验通过后迁移到新命名。当前 jar 既不是补丁版也不是基线版（例如 OTA
# 之后）时拒绝操作，避免把旧固件的 JAR 恢复到新固件上。
set -e
BASE=/lge/app_rw/hmi-carlife-full
MAN="$BASE/patch-manifest.env"
DST=/vw/hmi/Resources/skin1/viewhandler.jar

fail() { echo "ERROR: $*" >&2; exit 1; }
sha_of() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }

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

cur_sha=$(sha_of "$DST")
cur_size=$(wc -c < "$DST" | tr -d '[:space:]')
if [ "$cur_sha" = "$BASELINE_SHA256" ] && [ "$cur_size" = "$BASELINE_BYTES" ]; then
    echo "ALREADY_ROLLED_BACK dst_sha256=$cur_sha"
    exit 0
fi
[ "$cur_sha" = "$PATCHED_SHA256" ] || fail "current jar matches neither patched nor baseline; refusing (OTA?): $cur_sha"
[ "$cur_size" = "$PATCHED_BYTES" ] || fail "current jar size mismatch: $cur_size (expected $PATCHED_BYTES)"

BAK="$BASE/viewhandler.jar.orig.$BASELINE_SHA256"
LEGACY="$BASE/viewhandler.jar.orig"
if [ ! -f "$BAK" ] && [ -f "$LEGACY" ]; then
    legacy_sha=$(sha_of "$LEGACY")
    [ "$legacy_sha" = "$BASELINE_SHA256" ] || \
        fail "legacy backup $LEGACY (sha256 $legacy_sha) does not match baseline $BASELINE_SHA256; refusing to use it. Keep it, and restore the original jar from a firmware image or a known-good copy."
    TMP="$BAK.tmp.$$"
    cp -p "$LEGACY" "$TMP"
    [ "$(sha_of "$TMP")" = "$BASELINE_SHA256" ] || { rm -f "$TMP"; fail "legacy backup migration verification failed"; }
    mv "$TMP" "$BAK"
    sync
    echo "BACKUP_MIGRATED $LEGACY -> $BAK"
fi
[ -f "$BAK" ] || fail "missing backup $BAK. Obtain the baseline jar (sha256 $BASELINE_SHA256) from a firmware image or a known-good copy, place it at $BAK, then retry."
[ "$(sha_of "$BAK")" = "$BASELINE_SHA256" ] || fail "backup does not match baseline: $BAK"

TMP="$DST.carlife-rollback.$$"
cp -p "$DST" "$TMP"
cat "$BAK" > "$TMP"
new_sha=$(sha_of "$TMP")
[ "$new_sha" = "$BASELINE_SHA256" ] || { rm -f "$TMP"; fail "restored copy verification failed"; }
mv "$TMP" "$DST"
sync

echo "ROLLED_BACK dst_sha256=$new_sha"
echo "REBOOT_REQUIRED"
