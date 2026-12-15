"""How the app starts a user program's Python (Sources/EgePy/Backend.swift,
LabTests.swift) - tests start it exactly the same way.

`python3 -E -s -B -X utf8 -c BOOT script args...`, in the program's folder:
like `python3 main.py` (no -P "safe path"), Python's own checks that depend
on the startup folder behave as for the user's script (e.g. the "consider
renaming 'random.py'" hint). BOOT first takes that folder off sys.path, so
EgePy's own imports never pick up the user's files; the backend puts the
program's folder back in front before running it. When EgePy raised its
own open file limit, BOOT first puts back the one it was started with
(EGEPY_NOFILE, removed from the environment again).
"""
BOOT = ("import sys,os\n_v=os.environ.pop('EGEPY_NOFILE',None)\n"
        "if _v:\n import resource as _r;_r.setrlimit(_r.RLIMIT_NOFILE,(int(_v),_r.getrlimit(_r.RLIMIT_NOFILE)[1]));"
        "del sys.modules['resource'],_r\ndel _v\n"
        "sys.path.pop(0);B=sys.argv[1];sys.argv=sys.argv[1:];"
        "exec(compile(open(B,'rb').read(),B,'exec'),{'__name__':'__main__','__file__':B})")
FLAGS = ["-E", "-s", "-B", "-X", "utf8"]


def cmd(py, script, *args, unbuffered=False):
    return [py] + FLAGS + (["-u"] if unbuffered else []) + ["-c", BOOT, script] + list(args)
