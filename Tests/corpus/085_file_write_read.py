with open("notes.txt", "w", encoding="utf-8") as f:
    f.write("line one\n")
    f.write("satır iki\n")
    print("third", file=f)
with open("notes.txt", encoding="utf-8") as f:
    print(repr(f.read()))
with open("notes.txt", encoding="utf-8") as f:
    for i, line in enumerate(f, 1):
        print(i, line.rstrip())
