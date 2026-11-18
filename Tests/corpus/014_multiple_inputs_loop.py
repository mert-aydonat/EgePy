n = int(input("How many? "))
scores = []
for i in range(n):
    scores.append(int(input(f"Score {i + 1}: ")))
print("Scores:", scores)
print("Best:", max(scores), "Mean:", sum(scores) / n)
