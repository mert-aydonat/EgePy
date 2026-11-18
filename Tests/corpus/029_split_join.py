line = "red,green,,blue"
parts = line.split(",")
print(parts, len(parts))
print("a b  c".split(), "a b  c".split(" "))
print("-".join(["x", "y", "z"]), "".join(reversed("abc")))
print("k=v=w".split("=", 1), "a\nb\nc".splitlines())
