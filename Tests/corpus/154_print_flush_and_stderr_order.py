import sys
for i in range(3):
    print(i, end=' ', flush=True)
    print('e%d' % i, file=sys.stderr)
print()
sys.stdout.write('w')
print('!', file=sys.stderr)
print('end')
