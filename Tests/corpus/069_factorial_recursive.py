def fact(n):
    return 1 if n <= 1 else n * fact(n - 1)
for k in (0, 1, 5, 10, 20):
    print(k, fact(k))
