text = "elma armut elma\nkiraz elma armut\n"
with open("fruits.txt", "w", encoding="utf-8") as f:
    f.write(text)
counts = {}
with open("fruits.txt", encoding="utf-8") as f:
    for line in f:
        for w in line.split():
            counts[w] = counts.get(w, 0) + 1
print(sorted(counts.items()))
