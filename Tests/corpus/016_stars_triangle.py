height = int(input("Height:"))
for row in range(1, height + 1):
    for star in range(1, row + 1):
        print("*", end="")
    print()
