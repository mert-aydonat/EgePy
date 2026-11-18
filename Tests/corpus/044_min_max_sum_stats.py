data = [12, 7, 3, 19, 7, 25, 3]
print(min(data), max(data), sum(data), len(data), sum(data) / len(data))
print(sorted(set(data)), data.count(7), data.index(19))
srt = sorted(data)
mid = len(srt) // 2
print("median", srt[mid])
