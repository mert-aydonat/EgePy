def f(x):
    try:
        r = 100 // x
    except ZeroDivisionError:
        print("zero!")
        return None
    else:
        print("ok", r)
        return r
    finally:
        print("finally for", x)
print(f(7), f(0))
