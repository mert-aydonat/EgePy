def parse(s):
    try:
        return int(s)
    except ValueError:
        print("inner: bad", s)
        raise
for s in ("5", "five"):
    try:
        print(parse(s))
    except ValueError as e:
        print("outer:", e)
