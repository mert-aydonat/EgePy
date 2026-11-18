def find(items, x):
    for i in items:
        if i == x:
            return i
result = find([1, 2], 5)
print(result[0])
