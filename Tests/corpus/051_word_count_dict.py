text = "bir iki üç bir iki bir"
counts = {}
for w in text.split():
    counts[w] = counts.get(w, 0) + 1
print(counts)
for w, c in sorted(counts.items(), key=lambda kv: -kv[1]):
    print(w, c)
