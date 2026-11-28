#!/bin/sh
# 只读验收：逐项校验 CarLife 分辨率与 weston 面几何，任一不符返回非零。
#
#   sh verify.sh
#
# 校验项（任一失败即返回非零）：
#   1. manifest 存在且字段有效；已安装 viewhandler.jar 可读且 SHA-256 与
#      manifest 的 PATCHED_SHA256 一致；
#   2. /smartphoneintegration/resolutions/ 中 availresCL 为 1366x700；
#   3. weston 场景中 CarLife 面为 original 1366x700、dest 195,0,1365,700、
#      source 1,0,1365,700。
set -u
BASE=/lge/app_rw/hmi-carlife-full
DST=/vw/hmi/Resources/skin1/viewhandler.jar
MAN="$BASE/patch-manifest.env"
RSI=/lge/app_ro/bin/rsi-send
FAIL=0
T1="${TMPDIR:-/tmp}/carlife-resolutions.$$"
T2="${TMPDIR:-/tmp}/carlife-scene.$$"
trap 'rm -f "$T1" "$T2"' 0 1 2 15

pass() { echo "PASS: $*"; }
fail() { echo "FAIL: $*"; FAIL=1; }

MANIFEST_OK=0
if [ ! -f "$MAN" ]; then
    fail "manifest missing: $MAN"
else
    if . "$MAN"; then
        MANIFEST_OK=1
        for v in BASELINE_SHA256 PATCHED_SHA256; do
            eval "val=\${$v:-}"
            if [ ${#val} -ne 64 ]; then
                fail "manifest $v missing or not 64 hex chars"
                MANIFEST_OK=0
                continue
            fi
            case "$val" in *[!0-9a-f]*) fail "manifest $v is not lowercase hex"; MANIFEST_OK=0;; esac
        done
        for v in BASELINE_BYTES PATCHED_BYTES; do
            eval "val=\${$v:-}"
            case "$val" in ''|*[!0-9]*) fail "manifest $v missing or not numeric"; MANIFEST_OK=0;; esac
        done
    else
        fail "cannot read manifest: $MAN"
    fi
fi

if [ "$MANIFEST_OK" -eq 1 ]; then
    if [ ! -r "$DST" ]; then
        fail "cannot read installed jar: $DST"
    else
        got=$(sha256sum "$DST" 2>/dev/null | cut -d' ' -f1)
        if [ -n "$got" ] && [ "$got" = "$PATCHED_SHA256" ]; then
            pass "installed jar sha256 $got"
        else
            fail "installed jar sha256 $got != $PATCHED_SHA256"
        fi
    fi
fi

if "$RSI" --pretty get /smartphoneintegration/resolutions/ > "$T1" 2>/dev/null && [ -s "$T1" ]; then
    if awk '
        $1=="{" { w=0; h=0; hit=0 }
        /"canvasWidthInPx"/ { v=$NF; sub(/,$/,"",v); w=v+0 }
        /"canvasHeightInPx"/ { v=$NF; sub(/,$/,"",v); h=v+0 }
        /availresCL/ { hit=1 }
        ($1=="}" || $1=="},") { if (hit && w==1366 && h==700) ok=1 }
        END { exit(ok?0:1) }
    ' "$T1"; then
        pass "CarLife resolution availresCL = 1366x700"
    else
        fail "CarLife resolution availresCL != 1366x700"
        grep -B6 -A2 '"availresCL"' "$T1" | sed -n '1,12p'
    fi
else
    fail "cannot read /smartphoneintegration/resolutions/"
fi

if XDG_RUNTIME_DIR=/run/platform/weston LayerManagerControl get scene > "$T2" 2>/dev/null && [ -s "$T2" ]; then
    if awk '
        /- original size:/ {
            if ($0 ~ /x=1366, y=700/) { inblk=1; d=0; s=0 } else { inblk=0 }
            next
        }
        inblk && /- destination region:/ {
            if ($0 ~ /x=195, y=0, w=1365, h=700/) d=1
        }
        inblk && /- source region:/ {
            if ($0 ~ /x=1, y=0, w=1365, h=700/) s=1
        }
        inblk && /- orientation:/ {
            if (d && s) ok=1
            inblk=0
        }
        END { exit(ok?0:1) }
    ' "$T2"; then
        pass "CarLife surface 1366x700 at (195,0), source x=1"
    else
        fail "CarLife surface rect/source mismatch (expect original 1366x700, dest 195,0,1365,700, source 1,0,1365,700)"
        grep -B2 -A8 'x=1366, y=700' "$T2" | sed -n '1,14p'
    fi
else
    fail "cannot read weston scene"
fi

if [ "$FAIL" -eq 0 ]; then
    echo "VERIFY_OK"
    exit 0
fi
echo "VERIFY_FAILED"
exit 1
