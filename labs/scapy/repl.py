"""repl.py — replay a session file as a real interactive Python transcript.

usage: python repl.py <session.py>

Each source line is echoed after a ">>> " or "... " prompt, then pushed into
code.InteractiveConsole, exactly as if typed. Output, expression results and
tracebacks appear where the REPL would print them, and a traceback does not
stop the run.

Session file rules (a Node test enforces the second):
  - A line ending in "  # hide" runs but is not echoed. Use it only for pacing
    (sleeps), never to hide state the reader needs.
  - A blank line ends a compound statement (def, for, with, if), as in the
    REPL, so a block has no blank lines inside it.
  - Blank lines between top-level statements are skipped, not echoed.
"""
import code
import signal
import sys

HIDE = "  # hide"


class Console(code.InteractiveConsole):
    def write(self, data):
        # Tracebacks go to stdout, so they interleave with output in order.
        sys.stdout.write(data)
        sys.stdout.flush()


def main(path):
    # Die quietly when piped into head or grep -q, like any CLI.
    signal.signal(signal.SIGPIPE, signal.SIG_DFL)
    sys.stdout.reconfigure(line_buffering=True)
    sys.stderr = sys.stdout
    console = Console(locals={"__name__": "__console__"})
    more = False
    with open(path, encoding="utf-8") as f:
        lines = f.read().splitlines()
    for line in lines:
        hidden = line.endswith(HIDE)
        if not line.strip() and not more:
            continue
        if not hidden:
            print(("... " if more else ">>> ") + line if line.strip() else "...")
        more = console.push(line)
    if more:
        print("...")
        console.push("")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: repl.py <session.py>")
    main(sys.argv[1])
