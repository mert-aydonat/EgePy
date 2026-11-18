import sys
level = 0
def dive():
    global level
    level += 1
    dive()
try:
    dive()
except RecursionError as e:
    print("reached", level, "-", e)
sys.setrecursionlimit(300)
level = 0
try:
    dive()
except RecursionError:
    print("with 300:", level)
