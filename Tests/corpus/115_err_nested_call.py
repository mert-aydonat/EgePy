def parse(text):
    return [int(p) for p in text.split(",")]
def total(text):
    return sum(parse(text))
print(total("1,2,3"))
print(total("1,x,3"))
