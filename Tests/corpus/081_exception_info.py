try:
    {}["missing"]
except KeyError as e:
    print(type(e).__name__, e, e.args)
try:
    [].pop()
except IndexError as e:
    print(type(e).__name__, e)
try:
    int("x")
except Exception as e:
    print(type(e).__name__, str(e))
