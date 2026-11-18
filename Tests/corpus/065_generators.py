def countdown(n):
    while n > 0:
        yield n
        n -= 1
print(list(countdown(5)))
g = (x * x for x in range(4))
print(next(g), next(g), list(g))
def fib():
    a, b = 0, 1
    while True:
        yield a
        a, b = b, a + b
import itertools
print(list(itertools.islice(fib(), 10)))
