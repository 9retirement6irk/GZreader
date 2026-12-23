#!/system/bin/sh
# GZreader on the Nook 1st Edition and the Nook Simple Touch (TEST BUILD).
#
# Run as root, e.g. from a computer:   adb shell sh /data/gzreader/gzreader.sh
# or from GZreader's icon on the Nook 1st Edition (launcher.sh: the Nook's su
# is for adb only, so a root helper starts it).
#
# What it does, and undoes when GZreader closes:
#  1. gives GZreader's Linux programs what they expect on a Linux system:
#     /lib/ld-linux.so.3 (GZreader's own C library, in runtime/lib),
#     /bin/sh (BusyBox) and a resolv.conf for DNS (Android keeps its DNS
#     servers in properties);
#  2. pauses Android's interface (SIGSTOP: B&N's reading app and the system
#     server), so it doesn't draw over GZreader; Wi-Fi keeps running;
#  3. runs GZreader (koreader/) until you choose Exit, restarting it when it
#     asks to (after an update);
#  4. resumes Android, which redraws its screens.
# The changes to / are on the Nook's RAM disk: a restart undoes them too.

GZ=${GZ:-/data/gzreader}
RT=$GZ/runtime
BB=$RT/busybox

# Android 1.5's shell is minimal: run the rest with BusyBox's
if [ -z "$GZ_IN_BUSYBOX" ]; then
    chmod 755 $BB 2>/dev/null
    export GZ_IN_BUSYBOX=1
    exec $BB sh "$0" "$@"
fi

# (BusyBox's commands first: Android 1.5's own are few and different)
$BB mkdir -p $RT/bin && $BB --install -s $RT/bin 2>/dev/null
export PATH=$RT/bin:$PATH

LOG=$GZ/gzreader-start.log
log() { echo "$(date '+%F %T') $*" >> "$LOG"; echo "$*"; }
: > "$LOG"

if [ "$(id -u)" != "0" ]; then
    echo "GZreader needs root: run it with adb shell (or from GZreader's icon: sh $GZ/launcher.sh install, once)."
    exit 1
fi
if [ ! -x "$GZ/koreader/luajit" ] && [ ! -f "$GZ/koreader/luajit" ]; then
    echo "GZreader isn't in $GZ (expected $GZ/koreader/luajit)."
    exit 1
fi

# --- 0. the processor's speed ------------------------------------------------
# Both Nooks' kernels change it with the work there is, and both are set to
# do it slowly, to save the battery (the governor "conservative": the 1st
# Edition's kernel's own choice, one step up, 133 → 266 → 532 MHz, for every
# 0.3 s of solid work; a Simple Touch's init.rc asks for it: 2.4 s of solid
# work to leave 300 MHz for 600, 3.9 s to reach 800). A second or two of rest
# and they are at the lowest again, so reading, which is a pause and then a
# burst of work for each page, began every page turn at the lowest speed, and
# the short ones ended there. Both kernels also have "ondemand": full speed
# as soon as it sees work, the lowest again when there's none. GZreader runs
# with that, looking as often as the kernel lets it (every 0.05 s on the 1st
# Edition, 0.15 s on the Simple Touch), from here on; the Nook's own setting
# comes back when this script ends, however it ends. A file $GZ/cpu-governor
# with one word chooses otherwise: another governor of the kernel's
# (performance: full speed all the time), or keep (the Nook's).
# Read from the Nooks' own software (1.0.0 and 1.2.2), not timed on a Nook:
# the log line says what this one had.
# (begin cpu: tools/gzreader/tests/nook_cpu_test.py runs this part)
CPUFREQ=${GZ_CPUFREQ:-/sys/devices/system/cpu/cpu0/cpufreq}
CPU_OLD=
cpu_speed() {
    if [ ! -w "$CPUFREQ/scaling_governor" ]; then
        log "CPU: this Nook's kernel doesn't change its speed"
        return 0
    fi
    was=$(cat "$CPUFREQ/scaling_governor" 2>/dev/null)
    have=$(cat "$CPUFREQ/scaling_available_governors" 2>/dev/null)
    speeds=$(cat "$CPUFREQ/scaling_available_frequencies" 2>/dev/null)
    want=
    [ -f "$GZ/cpu-governor" ] && want=$(sed -n '1{s/[^a-z_]//g;p;}' "$GZ/cpu-governor")
    if [ -z "$want" ]; then
        # (only the two slow ones are replaced: a kernel set up otherwise is left as it is)
        case "$was" in conservative|powersave) want=ondemand ;; *) want=keep ;; esac
    fi
    if [ "$want" = keep ] || [ "$want" = "$was" ]; then
        log "CPU: $was, as the Nook has it (kHz: ${speeds:-?})"
        return 0
    fi
    case " $have " in
        *" $want "*) ;;
        *) log "CPU: no $want in this kernel ($have): $was stays"; return 0 ;;
    esac
    echo "$want" > "$CPUFREQ/scaling_governor" 2>/dev/null
    if [ "$(cat "$CPUFREQ/scaling_governor" 2>/dev/null)" != "$want" ]; then
        log "CPU: couldn't set $want: $was stays"
        return 0
    fi
    CPU_OLD=$was
    # (ondemand looks at the load every so often: as often as it allows)
    if [ "$want" = ondemand ] && [ -r "$CPUFREQ/ondemand/sampling_rate_min" ] && [ -w "$CPUFREQ/ondemand/sampling_rate" ]; then
        cat "$CPUFREQ/ondemand/sampling_rate_min" > "$CPUFREQ/ondemand/sampling_rate" 2>/dev/null
    fi
    every=$(cat "$CPUFREQ/$want/sampling_rate" 2>/dev/null)
    log "CPU: $was -> $want while GZreader runs (kHz: ${speeds:-?}${every:+; looks every $every us})"
}
restore_cpu() {
    [ -n "$CPU_OLD" ] || return 0
    echo "$CPU_OLD" > "$CPUFREQ/scaling_governor" 2>/dev/null && log "CPU: $CPU_OLD again"
    CPU_OLD=
}
# (end cpu)
cpu_speed
trap restore_cpu EXIT

# --- 1. a Linux system's basics -------------------------------------------
chmod 755 "$GZ/koreader/luajit" "$GZ/koreader/sdcv" "$GZ/koreader/tar" $RT/lib/* 2>/dev/null
mount -o remount,rw / 2>/dev/null
mkdir -p /lib /bin
for f in $RT/lib/*; do
    [ -e "/lib/${f##*/}" ] || ln -s "$f" "/lib/${f##*/}"
done
[ -e /bin/sh ] || ln -s $BB /bin/sh
[ -e /bin/busybox ] || ln -s $BB /bin/busybox
$BB --install -s /bin 2>/dev/null
mount -o remount,ro / 2>/dev/null

RUN=$GZ/run
# e-ink refreshes all full, with a flash (as up to 1.26.6): touch $GZ/eink-flash
[ -f "$GZ/eink-flash" ] && export GZ_NOOK_EPD=flash
mkdir -p $RUN

# The Simple Touch's e-ink settings that GZreader changes while it runs
# (frontend/device/nook/framebuffer_nst.lua: no flash forced on big updates,
# none held back, page flips off) and puts back itself when it closes. Noted
# here as well: a GZreader that stopped without closing would leave them, and
# the Nook's own pages would never get their cleaning flash again.
# (begin e-ink settings: tools/gzreader/tests/nook_start_test.py runs this part)
EPD_SYS=${GZ_EPD_SYS:-/sys/class/graphics/fb0}
EPD_KEPT=
keep_epd() {
    [ -e "$EPD_SYS/pgflip_refresh" ] || return 0
    for a in pgflip_refresh epd_percent epd_delay; do
        [ -r "$EPD_SYS/$a" ] && EPD_KEPT="$EPD_KEPT $a=$(cat "$EPD_SYS/$a")"
    done
    log "e-ink settings (Simple Touch):$EPD_KEPT"
}
restore_epd() {
    for kv in $EPD_KEPT; do
        a=${kv%%=*}
        v=${kv#*=}
        if [ "$(cat "$EPD_SYS/$a" 2>/dev/null)" != "$v" ]; then
            echo "$v" > "$EPD_SYS/$a" && log "e-ink: $a back to $v (GZreader stopped without putting it back)"
        fi
    done
    EPD_KEPT=
}
# (end e-ink settings)

# --- 1b. where the books go ------------------------------------------------
# Where the GZreader folder (books, audiobooks, downloads) goes: a microSD
# card when one is in and writable (more room), else the Nook's own storage
# (the 1st Edition's /system/media/sdcard, the Simple Touch's /media; GZreader
# tells the two Nooks apart by their screens). Both Nooks have their own
# storage on mmcblk0 and the card slot on mmcblk1. vold names what it mounts
# by device number, and the two kernels count differently: a 1st Edition's
# gives each of them 8 numbers (the card: 179:8-15; it lists the two as
# /dev/block//vold/179:3 and /dev/block//vold/179:9), a Simple Touch's 16
# (the card: 179:16-31, so /dev/block//vold/179:17; its own storage is
# 179:6). Neither has a FAT partition of its own at 8 or above, so 8-31 is
# the card on both. GZ_NOOK_HOME overrides it.
MOUNTS=${GZ_MOUNTS:-/proc/mounts}
# (begin card: tools/gzreader/tests/nook_start_test.py runs this part)
card_mount() {
    awk '$1 ~ /^\/dev\/block\/+(vold\/179:([89]|[12][0-9]|3[01])$|mmcblk1)/ && $3 ~ /^(vfat|msdos|fat)$/ && ("," $4 ",") ~ /,rw,/ { print $2; exit }' "$MOUNTS" 2>/dev/null
}
# (end card)
if [ -z "$GZ_NOOK_HOME" ]; then
    SD=$(card_mount)
    if [ -n "$SD" ] && mkdir -p "$SD/GZreader" 2>/dev/null && : > "$SD/GZreader/.gz-write-test" 2>/dev/null; then
        rm -f "$SD/GZreader/.gz-write-test"
        GZ_NOOK_HOME=$SD
        log "GZreader folder on the microSD card ($SD)"
    elif [ -d /sys/devices/platform/bravo-vfb ]; then GZ_NOOK_HOME=/system/media/sdcard
    elif [ -d /media ]; then GZ_NOOK_HOME=/media
    else GZ_NOOK_HOME=/sdcard
    fi
    # While the Nook is a USB drive on a computer, its storage isn't mounted
    # here: the folder would be an empty one on the root file system (books
    # written there vanish when the storage comes back, and fill the root).
    if ! awk -v d="$GZ_NOOK_HOME" '$2 == d { found = 1 } END { exit !found }' "$MOUNTS" 2>/dev/null; then
        log "the Nook's storage ($GZ_NOOK_HOME) isn't mounted: it's a USB drive on a computer"
        echo "The Nook's storage is in use as a USB drive: eject the Nook's drives on the computer, wait until"
        echo "the Nook shows its own screen again, then start GZreader. (GZreader keeps its books there.)"
        umount /system/etc 2>/dev/null
        exit 1
    fi
fi
export GZ_NOOK_HOME

# --- 1c. GZreader's files on the card ----------------------------------------
# (begin app parts: tools/gzreader/tests/nook_app_test.py runs this part)
# The Nook's own disk (/data, 242 MB on a 1st Edition) is shared with Android
# and was full: updates couldn't unpack. The parts of GZreader that are only
# read, not run (its Lua, fonts, hyphenation, translations) and its cache
# live on the microSD card when there is one, else on the Nook's own
# storage: $GZ_NOOK_HOME/GZreader/app (before 1.35 the hidden .gzreader-app:
# renamed at the next start; the fingerprints below are of paths inside it,
# so they still match). They're mounted into koreader/ while
# GZreader runs, so it sees one folder. Its programs and libraries (they need
# a Linux disk: the card is FAT) and its settings stay on /data. The first
# start moves them (a minute or two); a full package pushed over them later
# is moved again. Where they went is kept in $GZ/app-home: without that
# storage (the card taken out) GZreader doesn't start. GZ_NOOK_APP=here (or
# a file $GZ/app-here) brings everything back to /data and keeps it there.
[ -f "$GZ/app-here" ] && GZ_NOOK_APP=here
APP_PARTS="frontend plugins fonts data resources ffi jit l10n cache"
APP_BOUND=
APP_MOVED=
# GZreader's code on the card is checked before it runs (as root). Every
# Android app can write the card (and a computer over USB), so the
# fingerprints (SHA-256) of what runs there (the Lua and libraries in
# CODE_PARTS, and data/ca-bundle.crt, which the updater trusts) are kept on
# the Nook's own disk ($GZ/app-manifest, root's), made when GZreader puts
# them there, and compared at every start: a file changed, added or removed
# since stops GZreader starting. After an update (gzreader_update.lua leaves
# $GZ/app-manifest.renew) they're made again before GZreader runs again.
CODE_PARTS="frontend plugins ffi jit"
MANIFEST=$GZ/app-manifest
code_list() {
    (
        cd "$GZ/koreader" || exit 1
        for P in $CODE_PARTS; do
            case " $APP_BOUND " in *" $P "*) find "$P/" -type f \( -name '*.lua' -o -name '*.so' \) 2>/dev/null ;; esac
        done
        case " $APP_BOUND " in *" data "*) [ -f data/ca-bundle.crt ] && echo data/ca-bundle.crt ;; esac
    ) | sort | (cd "$GZ/koreader" && xargs -r sha256sum)
}
manifest_write() {
    code_list > "$MANIFEST.new" && mv "$MANIFEST.new" "$MANIFEST" && rm -f "$MANIFEST.renew"
}
# (0: as recorded; 1: changed, logged and said)
manifest_check() {
    [ -n "$APP_BOUND" ] || return 0
    if [ -n "$APP_MOVED" ] || [ -f "$MANIFEST.renew" ]; then
        manifest_write && log "app: the code on the card recorded ($(wc -l < "$MANIFEST") files)"
        return 0
    fi
    if [ ! -s "$MANIFEST" ]; then
        # (on the card from before this check existed: recorded as it is)
        manifest_write && log "app: the code on the card recorded for the first time ($(wc -l < "$MANIFEST") files)"
        return 0
    fi
    code_list > "$MANIFEST.now"
    # (what was recorded for the parts on the card now: one brought back to the Nook's disk isn't on it)
    awk -v parts=" $APP_BOUND " '{ split($2, a, "/"); if (index(parts, " " a[1] " ")) print }' "$MANIFEST" > "$MANIFEST.was"
    if cmp -s "$MANIFEST.was" "$MANIFEST.now"; then
        rm -f "$MANIFEST.now" "$MANIFEST.was"
        log "app: the code on the card is as GZreader left it"
        return 0
    fi
    changed=$(awk 'NR == FNR { seen[$0] = 1; next } !($0 in seen) { n++; if (n <= 5) printf "%s ", $2 } END { print "(" n + 0 ")" }' "$MANIFEST.now" "$MANIFEST.was")
    added=$(awk 'NR == FNR { seen[$0] = 1; next } !($0 in seen) { n++; if (n <= 5) printf "%s ", $2 } END { print "(" n + 0 ")" }' "$MANIFEST.was" "$MANIFEST.now")
    rm -f "$MANIFEST.now" "$MANIFEST.was"
    log "app: the code on the card changed since GZreader put it there: changed or gone $changed; new or changed $added"
    echo "GZreader's files on the card ($APP) were changed by something other than GZreader, so it won't run them."
    echo "Install the Nook package again (see the wiki: Install-Nook-1st-Edition)."
    return 1
}
bind_part() { mount -o bind "$1" "$2"; }
unbind_part() { umount "$1" 2>/dev/null || umount -l "$1" 2>/dev/null; }
part_bound() { awk -v d="$1" '$2 == d { found = 1 } END { exit !found }' "$MOUNTS" 2>/dev/null; }
files_in() { find "$1" -type f 2>/dev/null | wc -l; }
unbind_app() {
    for P in $APP_BOUND; do unbind_part "$GZ/koreader/$P"; done
    APP_BOUND=
}
# copy a folder to <dest> (a new folder), checked; the source is left as it is
copy_part() {
    rm -rf "$2.gz-new"
    if cp -r "$1" "$2.gz-new" 2>/dev/null && [ "$(files_in "$1")" = "$(files_in "$2.gz-new")" ]; then
        rm -rf "$2" && mv "$2.gz-new" "$2" && return 0
    fi
    rm -rf "$2.gz-new"
    return 1
}
app_parts() {
    APP_FILE=$GZ/app-home
    APP=$GZ_NOOK_HOME/GZreader/app
    OLD_APP=$GZ_NOOK_HOME/.gzreader-app
    [ -s "$APP_FILE" ] && APP=$(cat "$APP_FILE")
    # (left over from a GZreader that didn't close properly)
    for P in $APP_PARTS; do part_bound "$GZ/koreader/$P" && unbind_part "$GZ/koreader/$P"; done
    # (before 1.35: the hidden .gzreader-app; now GZreader/app, beside the books)
    if [ "$APP" = "$OLD_APP" ] && [ -f "$OLD_APP/.gz-app" ] && [ ! -e "$GZ_NOOK_HOME/GZreader/app" ]; then
        if mkdir -p "$GZ_NOOK_HOME/GZreader" && mv "$OLD_APP" "$GZ_NOOK_HOME/GZreader/app"; then
            APP=$GZ_NOOK_HOME/GZreader/app
            echo "$APP" > "$APP_FILE"
            log "app: .gzreader-app is GZreader/app now"
        else
            log "app: couldn't rename .gzreader-app to GZreader/app: it stays as it is"
        fi
    fi
    if [ -s "$APP_FILE" ] && [ ! -f "$APP/.gz-app" ]; then
        log "app: GZreader's files are in $APP, which isn't there (card taken out?)"
        echo "GZreader's files are on the storage it was started from ($APP): put that card back in."
        return 1
    fi
    if [ "$GZ_NOOK_APP" = "here" ]; then
        [ -s "$APP_FILE" ] || return 0
        back=1
        for P in $APP_PARTS; do
            K=$GZ/koreader/$P
            if [ -d "$APP/$P" ] && [ -z "$(ls -A "$K" 2>/dev/null)" ]; then
                rmdir "$K" 2>/dev/null
                if copy_part "$APP/$P" "$K"; then rm -rf "$APP/$P"
                else log "app: couldn't bring $P back (not enough room?): it stays in $APP"; mkdir -p "$K"; back=; fi
            fi
        done
        if [ -n "$back" ]; then
            rm -f "$APP_FILE"
            log "app: all of GZreader on the Nook's own disk again"
            return 0
        fi
    fi
    # (.nomedia: Android's media scanner leaves its fonts and pictures alone)
    if ! { mkdir -p "$APP" && : > "$APP/.gz-app" && : > "$APP/.nomedia"; } 2>/dev/null; then
        log "app: can't write $APP: GZreader stays on the Nook's own disk"
        return 0
    fi
    echo "$APP" > "$APP_FILE"
    for P in $APP_PARTS; do
        K=$GZ/koreader/$P
        [ "$P" = cache ] && mkdir -p "$K" "$APP/cache" # (there even when empty)
        if [ "$GZ_NOOK_APP" != "here" ] && [ -d "$K" ] && [ -n "$(ls -A "$K" 2>/dev/null)" ]; then
            # (on /data: the first start, or a full package pushed over it)
            log "app: moving $P to $APP ($(du -sk "$K" | cut -f1) KB)"
            if copy_part "$K" "$APP/$P"; then
                rm -rf "$K"
                APP_MOVED=1
            else
                log "app: couldn't copy $P (card full?): it stays on the Nook's own disk"
                continue
            fi
        fi
        [ -d "$APP/$P" ] || continue
        mkdir -p "$K"
        if bind_part "$APP/$P" "$K"; then
            APP_BOUND="$APP_BOUND $P"
        else
            log "app: couldn't mount $P from $APP"
            echo "GZreader couldn't use its files in $APP (see $LOG)."
            unbind_app
            return 1
        fi
    done
    log "app: on $APP:$APP_BOUND"
    if ! manifest_check; then
        unbind_app
        return 1
    fi
    # (Lua compiled at run time isn't cached on the card either: release packages come compiled)
    [ -n "$APP_BOUND" ] && export KO_NO_BYTECODE_CACHE=1
    return 0
}
# (end app parts)
app_parts || { umount /system/etc 2>/dev/null; exit 1; }

# DNS: Android's servers (properties) in a resolv.conf, over /system/etc
# for as long as GZreader runs (a copy of it plus resolv.conf)
set_dns() {
    umount /system/etc 2>/dev/null
    rm -rf $RUN/etc
    mkdir -p $RUN/etc
    cp -a /system/etc/. $RUN/etc/ 2>/dev/null
    : > $RUN/etc/resolv.conf
    for p in net.dns1 net.dns2 dhcp.eth0.dns1 dhcp.eth0.dns2 dhcp.tiwlan0.dns1 dhcp.tiwlan0.dns2 dhcp.wlan0.dns1; do
        ip=$(getprop $p 2>/dev/null)
        case "$ip" in
            [0-9]*) grep -q "nameserver $ip\$" $RUN/etc/resolv.conf || echo "nameserver $ip" >> $RUN/etc/resolv.conf ;;
        esac
    done
    [ -s $RUN/etc/resolv.conf ] || echo "nameserver 1.1.1.1" > $RUN/etc/resolv.conf
    grep -q localhost $RUN/etc/hosts 2>/dev/null || echo "127.0.0.1 localhost" >> $RUN/etc/hosts
    mount -o bind $RUN/etc /system/etc && log "DNS: $(tr '\n' ' ' < $RUN/etc/resolv.conf)"
}

# Wi-Fi: Android keeps it, but when its screen went off it switched Wi-Fi off
# (B&N's wifi_stop: eth0 down, the chip unpowered), and paused it can't turn
# it back on: GZreader's setup said "Error connecting to network". So, when
# there's no connection, it's brought up as Android does: B&N's wifi_start
# (powers the chip: /sys/power/wifi_pm, eth0 up; the Marvell chip takes a few
# seconds to appear), wpa_supplicant with the networks saved on the
# Nook, dhcpcd for an address. Taken down again on exit (Android left it
# off). GZ_NOOK_WIFI=off leaves Wi-Fi alone.
# That is a 1st Edition's Wi-Fi. A Simple Touch's is another chip under
# another name (tiwlan0: TI's driver module, its firmware loader and Android's
# own services bring it up) and has no /sys/power/wifi_pm: there GZreader
# uses the connection the Nook has, and says so when it has none (looking
# for eth0 it used to wait 25 seconds at every start, then go on without).
# (begin wifi: tools/gzreader/tests/nook_start_test.py runs this part)
WIFI_STARTED=
WIFI_PM=${GZ_WIFI_PM:-/sys/power/wifi_pm}
# (the Nook's own name for it: the property Android reads; else the one that's there)
WIFI_IF=$(getprop wifi.interface 2>/dev/null)
if [ -z "$WIFI_IF" ]; then
    for i in eth0 tiwlan0 wlan0; do
        if [ -e "/sys/class/net/$i" ]; then WIFI_IF=$i; break; fi
    done
fi
WIFI_IF=${WIFI_IF:-eth0}
wifi_up() {
    netcfg 2>/dev/null | awk -v i="$WIFI_IF" '$1 == i && $2 == "UP" && $3 != "0.0.0.0" { ok = 1 } END { exit !ok }'
}
wait_for() { # <seconds> <command...>
    n=$1; shift
    while [ "$n" -gt 0 ]; do "$@" && return 0; sleep 1; n=$((n - 1)); done
    return 1
}
dhcp_done() {
    [ "$(getprop dhcp.eth0.result)" = "ok" ] || wifi_up
}
start_wifi() {
    [ "$GZ_NOOK_WIFI" = "off" ] && return 0
    if wifi_up; then log "Wi-Fi: already connected ($WIFI_IF)"; return 0; fi
    if [ ! -e "$WIFI_PM" ]; then
        log "Wi-Fi: $WIFI_IF has no connection, and this Nook's Wi-Fi isn't switched on from here: connect in the Nook's settings, then start GZreader"
        return 1
    fi
    log "Wi-Fi: off (Android switched it off), connecting"
    WIFI_STARTED=1
    # (B&N's wifi_start.sh, done here: init's services didn't run for us, so
    # wpa_supplicant and dhcpcd are started directly too, as init.rc has them)
    echo 1 > "$WIFI_PM"
    if ! wait_for 25 test -e /sys/class/net/eth0; then log "Wi-Fi: the chip didn't come up"; return 1; fi
    ifconfig eth0 up 2>/dev/null
    rm -f /data/misc/wifi/sockets/wpa_ctrl_* 2>/dev/null
    /system/bin/wpa_supplicant -Dwext -ieth0 -c/system/etc/wifi/wpa_supplicant.conf -B > $RUN/wpa.log 2>&1
    sleep 1
    WPA_PID=$(pidof wpa_supplicant)
    if [ -z "$WPA_PID" ]; then log "Wi-Fi: wpa_supplicant didn't start ($(head -c 200 $RUN/wpa.log | tr '\n' ' '))"; return 1; fi
    log "Wi-Fi: wpa_supplicant running"
    setprop dhcp.eth0.result ""
    /system/bin/dhcpcd -ABKL eth0 > $RUN/dhcpcd.log 2>&1 &
    DHCP_PID=$!
    if ! wait_for 45 dhcp_done; then
        log "Wi-Fi: no address (no saved network in reach?)"
        return 1
    fi
    if ! wifi_up; then
        # (as Android's NetworkUtils does with dhcpcd's answer)
        ifconfig eth0 "$(getprop dhcp.eth0.ipaddress)" netmask "$(getprop dhcp.eth0.mask)" up 2>/dev/null
        route add default gw "$(getprop dhcp.eth0.gateway)" dev eth0 2>/dev/null
    fi
    wifi_up && log "Wi-Fi: connected"
    # power saving off: on, the chip naps between packets (2 pings in 5 lost,
    # 50-75 ms to the router, GZreader's HTTPS requests timing out); Android
    # manages it itself (frontend/device/nook/wifi_power.lua)
    log "Wi-Fi: $(cd "$GZ/koreader" && ./luajit frontend/device/nook/wifi_power.lua off 2>&1 | head -1)"
}
stop_wifi() {
    [ -n "$WIFI_STARTED" ] || return 0
    [ -n "$DHCP_PID" ] && kill "$DHCP_PID" 2>/dev/null
    for p in $(pidof dhcpcd) $(pidof wpa_supplicant); do kill "$p" 2>/dev/null; done
    # (B&N's wifi_stop.sh)
    ifconfig eth0 down 2>/dev/null
    echo 0 > "$WIFI_PM"
    WIFI_STARTED=
    log "Wi-Fi: off again, as Android left it"
}
# (end wifi)

# --- 2. pause Android's interface ----------------------------------------
: > $RUN/stopped
ZYGOTE=$(pidof zygote)
if [ -n "$ZYGOTE" ]; then
    for d in /proc/[0-9]*; do
        pid=${d#/proc/}
        ppid=$(cut -d' ' -f4 "$d/stat" 2>/dev/null)
        if [ "$ppid" = "$ZYGOTE" ]; then
            kill -STOP "$pid" 2>/dev/null && echo "$pid" >> $RUN/stopped
        fi
    done
    kill -STOP "$ZYGOTE" && echo "$ZYGOTE" >> $RUN/stopped
fi
log "paused Android: $(wc -l < $RUN/stopped) processes"
keep_epd
# Awake: when Android turned its screen off it asked the kernel to sleep
# (early suspend: the colour screen's LCD controller stopped), and nothing
# would wake it now that Android is paused: the colour screen stayed black.
# (GZreader then lights it, and puts the Nook to sleep itself.)
echo on > /sys/power/state 2>/dev/null && log "kernel awake (early suspend undone)"
sleep 1
start_wifi
set_dns

# Unaligned memory accesses: the 1st Edition's kernel stops a program that
# makes one ("User faults: 4 (signal)" in /proc/cpu/alignment: exit code
# 135, Bus error). GZreader's Nook build avoids them; any left are fixed up
# by the kernel (2, without logging each one: logging them froze the Nook)
# while GZreader runs, and the Nook's own setting comes back afterwards.
ALIGN_OLD=
if [ -w /proc/cpu/alignment ]; then
    ALIGN_OLD=$(sed -n 's/^User faults:[[:space:]]*\([0-9]\).*/\1/p' /proc/cpu/alignment)
    ALIGN_START=$(sed -n 's/^User:[[:space:]]*\([0-9]*\).*/\1/p' /proc/cpu/alignment)
    echo 2 > /proc/cpu/alignment && log "unaligned accesses: fixed up (the Nook's setting: ${ALIGN_OLD:-?})"
fi
restore_alignment() {
    [ -n "$ALIGN_OLD" ] || return 0
    n=$(sed -n 's/^User:[[:space:]]*\([0-9]*\).*/\1/p' /proc/cpu/alignment)
    log "unaligned accesses fixed up while GZreader ran: $(( ${n:-0} - ${ALIGN_START:-0} ))"
    echo "$ALIGN_OLD" > /proc/cpu/alignment
    ALIGN_OLD=
}

resume_android() {
    restore_alignment
    stop_wifi
    umount /system/etc 2>/dev/null
    unbind_app
    restore_epd
    if [ -s $RUN/stopped ]; then
        while read -r pid; do kill -CONT "$pid" 2>/dev/null; done < $RUN/stopped
        : > $RUN/stopped
        log "resumed Android"
    fi
}
trap 'resume_android; exit 1' INT TERM HUP

# --- 3. GZreader -----------------------------------------------------------
cd "$GZ/koreader" || exit 1
export PATH=/bin:$PATH
export LC_ALL=en_US.UTF-8
export STARDICT_DATA_DIR=data/dict
export EXT_FONT_DIR="/system/fonts;$GZ_NOOK_HOME/fonts"
export HOME=$GZ_NOOK_HOME
mkdir -p "$GZ_NOOK_HOME/GZreader" 2>/dev/null
RETURN_VALUE=85
while [ "$RETURN_VALUE" -eq 85 ]; do
    # (an update just installed: its code on the card recorded before it runs)
    [ -f "$MANIFEST.renew" ] && [ -n "$APP_BOUND" ] && manifest_write && log "app: the code on the card recorded after an update"
    ./luajit ./reader.lua "$@" >> crash.log 2>&1
    RETURN_VALUE=$?
    log "GZreader exited with $RETURN_VALUE"
    sync
done

# --- 4. back to Android ------------------------------------------------------
resume_android
exit 0
