def deep_sum(x):
    if isinstance(x, list):
        return sum(deep_sum(i) for i in x)
    return x
print(deep_sum([1, [2, [3, [4]], 5], [[6]]]))
def flatten(x):
    return [y for i in x for y in flatten(i)] if isinstance(x, list) else [x]
print(flatten([1, [2, [3]], [4, [5, [6]]]]))
