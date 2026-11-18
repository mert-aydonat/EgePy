import csv
rows = [["name", "score"], ["Ali", "90"], ["Ece", "85"]]
with open("data.csv", "w", newline="") as f:
    csv.writer(f).writerows(rows)
with open("data.csv", newline="") as f:
    for row in csv.DictReader(f):
        print(row["name"], int(row["score"]) + 1)
