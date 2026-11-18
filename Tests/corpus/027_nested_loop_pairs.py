count = 0
for a in range(1, 5):
    for b in range(a, 5):
        if (a + b) % 2 == 0:
            print((a, b), end=" ")
            count += 1
print()
print("pairs:", count)
