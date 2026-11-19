import sys
sys.stdout.buffer.write(b'bytes ok\n')
sys.stdout.flush()
print(sys.stdout.encoding, sys.stdout.isatty())
