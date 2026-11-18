a = [64, 34, 25, 12, 22, 11, 90]
n = len(a)
for i in range(n):
    swapped = False
    for j in range(n - i - 1):
        if a[j] > a[j + 1]:
            a[j], a[j + 1] = a[j + 1], a[j]
            swapped = True
    if not swapped:
        break
    print("pass", i + 1, a)
print(a)
