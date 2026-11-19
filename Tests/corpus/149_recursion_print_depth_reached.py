import sys
level = 0
def dive():
    global level
    level += 1
    print(level, end=' ', file=sys.stdout)
    dive()
try:
    dive()
except RecursionError:
    print()
    print('reached', level)
