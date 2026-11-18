nums = [5, -2, 9, 0, -7, 3]
print(sorted(nums), sorted(nums, reverse=True), sorted(nums, key=abs))
words = ["banana", "Apple", "cherry", "apple"]
print(sorted(words), sorted(words, key=str.lower), sorted(words, key=len))
pairs = [("b", 2), ("a", 2), ("c", 1)]
print(sorted(pairs, key=lambda p: (p[1], p[0])))
