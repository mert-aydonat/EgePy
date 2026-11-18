names = ["Ali", "Ayşe", "Can"]
ages = [20, 22, 19]
for i, name in enumerate(names, start=1):
    print(i, name)
for name, age in zip(names, ages):
    print(f"{name} is {age}")
print(list(zip("ab", [1, 2, 3])))
