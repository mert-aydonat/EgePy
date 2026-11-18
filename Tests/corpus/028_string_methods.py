s = "  Hello, World of Python  "
print(repr(s.strip()), repr(s.lstrip()), repr(s.rstrip()))
t = s.strip()
print(t.upper(), t.lower(), t.title(), t.swapcase(), t.capitalize())
print(t.find("o"), t.rfind("o"), t.find("z"), t.count("o"), t.index("World"))
print(t.replace("o", "0"), t.replace("o", "0", 1))
print(t.startswith("Hell"), t.endswith("on"), "World" in t)
