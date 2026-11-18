nums = [1, 2, 3, 4, 5, 6]
print(list(map(lambda x: x * 10, nums)))
print(list(filter(lambda x: x % 2, nums)))
from functools import reduce
print(reduce(lambda a, b: a * b, nums))
print(sorted(nums, key=lambda x: (x % 3, -x)))
