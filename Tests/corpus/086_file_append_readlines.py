for i in range(3):
    with open("log.txt", "a") as f:
        f.write(f"entry {i}\n")
with open("log.txt") as f:
    lines = f.readlines()
print(lines, len(lines))
