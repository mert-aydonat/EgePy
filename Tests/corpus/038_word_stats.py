sentence = "the quick brown fox jumps over the lazy dog the end"
words = sentence.split()
print("words:", len(words), "unique:", len(set(words)))
longest = max(words, key=len)
print("longest:", longest, len(longest))
print(sorted(words, key=lambda w: (-len(w), w))[:4])
