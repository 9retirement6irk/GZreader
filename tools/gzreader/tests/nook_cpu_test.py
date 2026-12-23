#!/usr/bin/env python3
"""The Nooks' processor speed while GZreader runs (platform/nook/gzreader.sh,
"cpu").

The start script's part between "(begin cpu" and "(end cpu)" is run under sh
on a computer, with the kernel's cpufreq folder played by a temporary one.
The two Nooks as their own firmware has them: the 1st Edition's kernel
(1.0.0) starts with the governor "conservative" and has 532, 266 and 133
MHz; the Simple Touch's init.rc (1.2.2) writes "conservative", with 800, 600
and 300 MHz; both kernels have ondemand, performance and userspace too.
Checks: conservative becomes ondemand, looking at the load as often as the
kernel allows, and comes back at the end, however the script ends; a kernel
set up otherwise is left alone; the file cpu-governor chooses another, or
keep; a word the kernel doesn't know changes nothing.

    python3 tools/gzreader/tests/nook_cpu_test.py
"""
import glob
import os
import shutil
import subprocess
import sys
import tempfile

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


def source():
    return open(os.path.join(REPO, "platform", "nook", "gzreader.sh")).read()


def block():
    text = source()
    start = text.index("(begin cpu")
    start = text.index("\n", start) + 1
    end = text.index("# (end cpu)")
    return text[start:end]


def main():
    work = tempfile.mkdtemp(prefix="gz-cpu-")
    sh = shutil.which("busybox")
    real = os.environ.get("GZ_TEST_BUSYBOX") or sh or next(iter(sorted(glob.glob("/nix/store/*-busybox-*/bin/busybox"))), None)
    shell = [real, "sh"] if real else ["sh"]
    print("shell:", " ".join(shell))
    cpu = os.path.join(work, "cpufreq")
    gz = os.path.join(work, "gzreader")
    log = os.path.join(work, "log")

    def read(*p):
        try:
            return open(os.path.join(*p)).read().strip()
        except OSError:
            return None

    def nook(governor, governors="conservative ondemand userspace performance", speeds="532000 266000 133000",
             rate="100000", rate_min="50000", choice=None, cpufreq=True):
        for d in (cpu, gz):
            shutil.rmtree(d, ignore_errors=True)
        os.makedirs(gz)
        if os.path.exists(log):
            os.remove(log)
        if cpufreq:
            os.makedirs(os.path.join(cpu, "ondemand"))
            for name, value in (("scaling_governor", governor), ("scaling_available_governors", governors),
                                ("scaling_available_frequencies", speeds), ("ondemand/sampling_rate", rate),
                                ("ondemand/sampling_rate_min", rate_min)):
                open(os.path.join(cpu, name), "w").write(value + "\n")
        if choice is not None:
            open(os.path.join(gz, "cpu-governor"), "w").write(choice)

    def run(what):
        script = 'log() { echo "$*" >> "$LOG"; }\n' + block() + "\n" + what + "\n"
        r = subprocess.run(shell + ["-c", script], capture_output=True, text=True, timeout=60,
                           env=dict(os.environ, LOG=log, GZ=gz, GZ_CPUFREQ=cpu))
        return r, (read(log) or "")

    try:
        nook("conservative")
        r, lines = run('cpu_speed; echo "now=$(cat $CPUFREQ/scaling_governor) old=$CPU_OLD"')
        check("now=ondemand old=conservative" in r.stdout, "1st Edition (conservative: a step each 0.3 s of work): ondemand while GZreader runs")
        check(read(cpu, "ondemand", "sampling_rate") == "50000", "…looking at the load as often as the kernel allows (sampling_rate_min)")
        check("CPU: conservative -> ondemand while GZreader runs" in lines and "532000 266000 133000" in lines and "50000 us" in lines,
              "…and the start log says so, with the Nook's speeds")
        nook("conservative")
        r, lines = run("cpu_speed; restore_cpu; restore_cpu")
        check(read(cpu, "scaling_governor") == "conservative" and lines.count("CPU: conservative again") == 1,
              "the Nook's own governor again at the end (once)")
        nook("conservative")
        r, lines = run("cpu_speed; trap restore_cpu EXIT; exit 3")
        check(r.returncode == 3 and read(cpu, "scaling_governor") == "conservative", "…also when the script stops early (its EXIT trap)")
        nook("conservative")
        r, lines = run("cpu_speed; trap restore_cpu EXIT; trap 'exit 1' INT TERM HUP; kill -TERM $$; sleep 5")
        check(r.returncode == 1 and read(cpu, "scaling_governor") == "conservative" and "trap 'resume_android; exit 1' INT TERM HUP" in source(),
              "…and when a signal stops it (the script's trap for those ends with exit: the EXIT trap runs after it)")
        src = source()
        after = src[src.index("# (end cpu)"):]
        check(after.split("\n")[1:3] == ["cpu_speed", "trap restore_cpu EXIT"], "the script sets the speed and its EXIT trap right after that part")
        check(src.index("# (end cpu)") < src.index("app_parts ||") and src.index("# (end cpu)") < src.index("--- 1. a Linux system's basics"),
              "…before the work of starting (the files on the card are checked at every start)")

        nook("conservative", speeds="300000 600000 800000", rate="300000", rate_min="150000")
        r, lines = run("cpu_speed")
        check(read(cpu, "scaling_governor") == "ondemand" and read(cpu, "ondemand", "sampling_rate") == "150000"
              and "300000 600000 800000" in lines, "Simple Touch (init.rc's conservative, 300/600/800 MHz): ondemand too")

        for governor in ("ondemand", "performance", "interactive"):
            nook(governor, governors="conservative ondemand interactive userspace performance")
            r, lines = run('cpu_speed; echo "old=[$CPU_OLD]"')
            check(read(cpu, "scaling_governor") == governor and "old=[]" in r.stdout and ("CPU: %s, as the Nook has it" % governor) in lines
                  and read(cpu, "ondemand", "sampling_rate") == "100000", "a kernel already on %s: left as it is" % governor)

        nook("conservative", choice="performance\n")
        r, lines = run("cpu_speed")
        check(read(cpu, "scaling_governor") == "performance" and "conservative -> performance" in lines and "looks every" not in lines,
              "cpu-governor says performance: full speed all the time")
        nook("conservative", choice="performance\n")
        r, lines = run("cpu_speed; restore_cpu")
        check(read(cpu, "scaling_governor") == "conservative", "…and the Nook's own again at the end")
        nook("conservative", choice="keep\n")
        r, lines = run("cpu_speed")
        check(read(cpu, "scaling_governor") == "conservative" and "as the Nook has it" in lines, "cpu-governor says keep: the Nook's own stays")
        nook("conservative", choice="turbo\n")
        r, lines = run("cpu_speed")
        check(read(cpu, "scaling_governor") == "conservative" and "no turbo in this kernel" in lines, "a governor the kernel doesn't have: nothing changes, and it says so")
        nook("conservative", choice="perfor mance; touch %s/oops\n" % work)
        r, lines = run("cpu_speed")
        check(read(cpu, "scaling_governor") == "conservative" and not os.path.exists(os.path.join(work, "oops")),
              "the file's word is only ever a name (letters and _): nothing in it is run")
        nook("conservative", choice="")
        r, lines = run("cpu_speed")
        check(read(cpu, "scaling_governor") == "ondemand", "an empty cpu-governor file: as without one")
        nook("conservative", governors="conservative userspace performance")
        r, lines = run("cpu_speed")
        check(read(cpu, "scaling_governor") == "conservative" and "no ondemand in this kernel" in lines, "a kernel without ondemand: conservative stays")
        nook("conservative", cpufreq=False)
        r, lines = run('cpu_speed; restore_cpu; echo "rc=$?"')
        check("rc=0" in r.stdout and "doesn't change its speed" in lines and not os.path.exists(cpu), "a kernel that doesn't change speed: nothing written")
    finally:
        shutil.rmtree(work, ignore_errors=True)
    print("%d passed, %d failed" % (passed, failed))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
