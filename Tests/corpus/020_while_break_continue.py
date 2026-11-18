i = 0
while i < 20:
    i += 1
    if i % 3 == 0:
        continue
    if i > 14:
        break
    print(i, end=" ")
print("\nstopped at", i)
