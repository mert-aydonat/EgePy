school = {"9A": {"Ali": [80, 90], "Ece": [95, 85]}, "9B": {"Can": [70, 75]}}
for cls, students in school.items():
    for name, marks in students.items():
        print(cls, name, sum(marks) / len(marks))
print(school["9A"]["Ece"][0])
