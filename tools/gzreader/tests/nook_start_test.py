#!/usr/bin/env python3
"""The Nook start script on both Nooks (platform/nook/gzreader.sh): which
mount is the microSD card, which Wi-Fi it uses, and the Simple Touch's
e-ink settings put back after a GZreader that didn't close.

The script's parts between "(begin card" / "(end card)", "(begin wifi" /
"(end wifi)" and "(begin e-ink settings" / "(end e-ink settings)" are run
under sh on a computer, with the mount table and the settings as files and
Android's commands (getprop, netcfg…) played by shell functions.

What they are checked against is each Nook's own firmware:
- the 1st Edition's kernel gives a storage device 8 device numbers, so vold
  mounts the card as 179:8-15 (seen on a Nook: /dev/block//vold/179:9); its
  Wi-Fi is eth0, switched on through /sys/power/wifi_pm;
- the Simple Touch's (firmware 1.2.2) gives 16 (mmc_blk_probe: alloc_disk(16)),
  so its card is 179:16-31 and its own storage 179:6 (vold.conf: partition 6
  at /media); its Wi-Fi is tiwlan0 (build.prop: wifi.interface) and it has
  no wifi_pm; its e-ink driver's settings are files in
  /sys/class/graphics/fb0 (init.rc: epd_percent 85, epd_delay 100).

    python3 tools/gzreader/tests/nook_start_test.py
"""
import glob
import os
import shutil
import subprocess
import sys
import tempfile
import time

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
passed = failed = 0


def check(cond, msg):
    global passed, failed
    if cond:
        passed += 1
        print("  ok  ", msg)
    else:
        failed += 1
        print("  FAIL", msg)


def block(name):
    text = open(os.path.join(REPO, "platform", "nook", "gzreader.sh")).read()
    start = text.index("(begin %s" % name)
    start = text.index("\n", start) + 1
    end = text.index("# (end %s)" % name)
    return text[start:end]


# Android's commands, as each Nook answers them: GZ_T_IF (wifi.interface),
# GZ_T_NETCFG (netcfg's lines), and no waiting
WIFI_STUBS = r'''
log() { echo "$*" >> "$LOG"; }
getprop() { case "$1" in wifi.interface) echo "$GZ_T_IF" ;; *) echo "" ;; esac; }
setprop() { :; }
netcfg() { printf '%s\n' "$GZ_T_NETCFG"; }
ifconfig() { echo "ifconfig $*" >> "$LOG"; }
route() { :; }
pidof() { :; }
sleep() { :; }
RUN=$GZ_T_RUN
GZ=$GZ_T_RUN
'''


def main():
    work = tempfile.mkdtemp(prefix="gz-start-")
    sh = shutil.which("busybox")
    real = os.environ.get("GZ_TEST_BUSYBOX") or sh or next(iter(sorted(glob.glob("/nix/store/*-busybox-*/bin/busybox"))), None)
    shell = [real, "sh"] if real else ["sh"]
    print("shell:", " ".join(shell))
    try:
        # ---------------------------------------------------------- the card
        mounts = os.path.join(work, "mounts")

        def card(table):
            open(mounts, "w").write(table)
            script = "MOUNTS=%s\n%s\ncard_mount\n" % (mounts, block("card"))
            return subprocess.run(shell + ["-c", script], capture_output=True, text=True).stdout.strip()

        nook1 = ("rootfs / rootfs rw 0 0\n"
                 "/dev/block//vold/179:3 /system/media/sdcard vfat rw,dirsync,nosuid,nodev,noexec,uid=1000,gid=1000 0 0\n"
                 "/dev/block//vold/179:9 /sdcard vfat rw,dirsync,nosuid,nodev,noexec,uid=1000,gid=1000 0 0\n")
        check(card(nook1) == "/sdcard", "1st Edition: the card is vold's 179:9 (8 device numbers each: the card is 179:8-15)")
        check(card(nook1.replace("179:9 ", "179:8 ")) == "/sdcard", "…or 179:8, a card without a partition table")
        check(card("\n".join(nook1.splitlines()[:2]) + "\n") == "", "1st Edition without a card: none (its own storage, 179:3, isn't one)")
        nst = ("rootfs / rootfs ro 0 0\n"
               "/dev/block/mmcblk0p2 /rom vfat rw,sync,noatime,nodiratime,uid=1000,gid=1000 0 0\n"
               "/dev/block/mmcblk0p5 /system ext2 ro 0 0\n"
               "/dev/block/mmcblk0p8 /data ext3 rw,nosuid,nodev,noatime,nodiratime 0 0\n"
               "/dev/block//vold/179:6 /media vfat rw,dirsync,nosuid,nodev,noexec,uid=1000,gid=1015,utf8 0 0\n"
               "/dev/block//vold/179:17 /sdcard vfat rw,dirsync,nosuid,nodev,noexec,uid=1000,gid=1015,utf8 0 0\n")
        check(card(nst) == "/sdcard", "Simple Touch: the card is vold's 179:17 (16 device numbers each: the card is 179:16-31)")
        check(card(nst.replace("179:17 ", "179:16 ")) == "/sdcard", "…or 179:16, a card without a partition table")
        check(card("\n".join(nst.splitlines()[:5]) + "\n") == "",
              "Simple Touch without a card: none (its own storage, 179:6, and the Nook's /rom aren't one)")
        check(card(nst.replace("179:17 /sdcard vfat rw,", "179:17 /sdcard vfat ro,")) == "", "a card mounted read-only isn't used")
        check(card("/dev/block/mmcblk1p1 /sdcard vfat rw,noatime 0 0\n") == "/sdcard", "a card mounted by its device name (mmcblk1p1)")
        check(card("/dev/block//vold/179:32 /sdcard vfat rw 0 0\n/dev/block//vold/179:7 /x vfat rw 0 0\n") == "",
              "numbers outside 8-31 (the Nook's own storage, a third device) aren't the card")

        # ------------------------------------------------------------- Wi-Fi
        log = os.path.join(work, "log")
        pm = os.path.join(work, "wifi_pm")

        def wifi(iface, netcfg, has_pm, what="start_wifi; echo rc=$?", env_extra=None):
            for f in (log, pm):
                if os.path.exists(f):
                    os.remove(f)
            if has_pm:
                open(pm, "w").write("0\n")
            env = dict(os.environ, LOG=log, GZ_T_IF=iface, GZ_T_NETCFG=netcfg, GZ_WIFI_PM=pm, GZ_T_RUN=work)
            env.update(env_extra or {})
            script = WIFI_STUBS + block("wifi") + "\n" + what + "\n"
            t0 = time.time()
            r = subprocess.run(shell + ["-c", script], capture_output=True, text=True, env=env, timeout=60)
            lines = open(log).read() if os.path.exists(log) else ""
            return r.stdout, lines, time.time() - t0

        up = "lo       UP    127.0.0.1       255.0.0.0       0x00000049\n%s  UP    192.168.1.23    255.255.255.0   0x00001043"
        down = "lo       UP    127.0.0.1       255.0.0.0       0x00000049\n%s  DOWN  0.0.0.0         0.0.0.0         0x00001002"

        out, lines, _t = wifi("tiwlan0", up % "tiwlan0", False)
        check("rc=0" in out and "already connected (tiwlan0)" in lines,
              "Simple Touch, connected: its connection (tiwlan0) is used as it is")
        out, lines, took = wifi("tiwlan0", down % "tiwlan0", False)
        check("rc=1" in out and "connect in the Nook's settings" in lines and "tiwlan0" in lines,
              "Simple Touch, not connected: says so (its Wi-Fi isn't switched on from here)")
        check(took < 5 and "chip didn't come up" not in lines and "ifconfig" not in lines and not os.path.exists(pm),
              "…at once: no waiting for a 1st Edition's eth0, nothing of its Wi-Fi touched")
        out, lines, _t = wifi("", up % "tiwlan0", False, "echo if=$WIFI_IF")
        check(out.strip() in ("if=eth0", "if=tiwlan0", "if=wlan0"), "no wifi.interface property: a name all the same (%s)" % out.strip())
        out, lines, _t = wifi("tiwlan0", up % "tiwlan0", False, env_extra={"GZ_NOOK_WIFI": "off"})
        check("rc=0" in out and lines == "", "GZ_NOOK_WIFI=off: Wi-Fi left alone")

        out, lines, _t = wifi("eth0", up % "eth0    ", True)
        check("rc=0" in out and "already connected (eth0)" in lines and open(pm).read() == "0\n",
              "1st Edition, connected: used as it is, the chip's power not touched")
        out, lines, _t = wifi("eth0", down % "eth0    ", True)
        check("rc=1" in out and "off (Android switched it off), connecting" in lines and open(pm).read().strip() == "1",
              "1st Edition, off: switched on as before (the chip powered through wifi_pm)")
        check("connect in the Nook's settings" not in lines, "…and never told to connect in the Nook's settings")
        out, lines, _t = wifi("eth0", down % "eth0    ", True, "start_wifi; stop_wifi; echo rc=$?")
        check("off again, as Android left it" in lines and open(pm).read().strip() == "0", "…and off again at the end, as Android left it")
        out, lines, _t = wifi("eth0", up % "tiwlan0", True)
        check("already connected" not in lines, "another interface's address doesn't count as this one's connection")

        # --------------------------------- the Simple Touch's e-ink settings
        epd = os.path.join(work, "fb0")

        def eink(files, between):
            shutil.rmtree(epd, ignore_errors=True)
            os.makedirs(epd)
            for name, value in files.items():
                open(os.path.join(epd, name), "w").write(value + "\n")
            if os.path.exists(log):
                os.remove(log)
            script = 'log() { echo "$*" >> "$LOG"; }\n' + block("e-ink settings") + "\nkeep_epd\n" + between + "\nrestore_epd\n"
            subprocess.run(shell + ["-c", script], capture_output=True, text=True, env=dict(os.environ, LOG=log, GZ_EPD_SYS=epd), timeout=60)
            now = {name: open(os.path.join(epd, name)).read().strip() for name in os.listdir(epd)}
            return now, (open(log).read() if os.path.exists(log) else "")

        nook = {"pgflip_refresh": "0", "epd_percent": "85", "epd_delay": "100"}
        # (GZreader closed properly: it put them back itself)
        now, lines = eink(nook, "echo 0 > $EPD_SYS/epd_percent; echo 0 > $EPD_SYS/epd_delay; echo 85 > $EPD_SYS/epd_percent; echo 100 > $EPD_SYS/epd_delay")
        check(now == nook and "pgflip_refresh=0 epd_percent=85 epd_delay=100" in lines and "back to" not in lines,
              "Simple Touch: its e-ink settings noted; GZreader put them back itself: nothing more to do")
        now, lines = eink(nook, "echo 0 > $EPD_SYS/epd_percent; echo 0 > $EPD_SYS/epd_delay")
        check(now == nook and "epd_percent back to 85" in lines and "epd_delay back to 100" in lines,
              "GZreader stopped without closing: the flash on big updates and its delay are put back before Android goes on")
        now, lines = eink({}, "echo 1 > $EPD_SYS/stray")
        check(now == {"stray": "1"} and lines == "", "1st Edition (no such settings): nothing noted, nothing written")
    finally:
        shutil.rmtree(work, ignore_errors=True)
    print("%d passed, %d failed" % (passed, failed))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
