def gcd(a, b):
    return a if b == 0 else gcd(b, a % b)
def power(x, n):
    if n == 0:
        return 1
    half = power(x, n // 2)
    return half * half * (x if n % 2 else 1)
print(gcd(84, 36), gcd(17, 5), power(2, 30), power(3, 7))
