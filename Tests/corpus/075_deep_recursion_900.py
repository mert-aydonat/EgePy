def depth(n):
    return 0 if n == 0 else 1 + depth(n - 1)
print(depth(900))
def fact(n):
    return 1 if n <= 1 else n * fact(n - 1)
print(len(str(fact(900))))
