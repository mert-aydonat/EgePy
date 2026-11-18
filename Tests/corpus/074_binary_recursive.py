def to_binary(n):
    return str(n) if n < 2 else to_binary(n // 2) + str(n % 2)
for n in (0, 1, 5, 10, 255):
    print(n, to_binary(n), bin(n)[2:])
