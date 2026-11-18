import sys
print("normal output")
print("warning: something", file=sys.stderr)
sys.stderr.write("raw stderr\n")
print("more output", end="")
print()
