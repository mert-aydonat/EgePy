counter = 0
def stats(xs):
    global counter
    counter += 1
    return min(xs), max(xs), sum(xs) / len(xs)
lo, hi, avg = stats([4, 8, 6])
print(lo, hi, avg, counter)
def outer():
    x = 1
    def inner():
        nonlocal x
        x += 1
        return x
    return inner(), inner(), x
print(outer())
