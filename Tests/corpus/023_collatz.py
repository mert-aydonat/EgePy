n = int(input("n = "))
steps = 0
while n != 1:
    print(n, end=" -> ")
    n = n // 2 if n % 2 == 0 else 3 * n + 1
    steps += 1
print(1)
print("steps:", steps)
