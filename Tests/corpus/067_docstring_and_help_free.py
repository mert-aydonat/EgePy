def area(r):
    """Area of a circle with radius r."""
    import math
    return math.pi * r ** 2
print(area.__doc__)
print(f"{area(2):.4f}")
