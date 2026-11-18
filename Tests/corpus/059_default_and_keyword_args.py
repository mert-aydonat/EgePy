def greet(name, greeting="Hello", punct="!"):
    return f"{greeting}, {name}{punct}"
print(greet("Ada"))
print(greet("Bob", "Hi"))
print(greet(punct="?", name="Cem"))
