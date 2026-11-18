total = 0
while True:
    line = input("Value (0 to stop): ")
    if line == "0":
        break
    total += int(line)
print("Total =", total)
