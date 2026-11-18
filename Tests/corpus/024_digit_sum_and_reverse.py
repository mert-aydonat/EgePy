n = int(input("Number: "))
s, r, m = 0, 0, n
while m > 0:
    s += m % 10
    r = r * 10 + m % 10
    m //= 10
print("digit sum", s, "reversed", r)
