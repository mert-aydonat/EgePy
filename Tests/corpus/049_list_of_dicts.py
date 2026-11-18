students = [{"name": "Ali", "grade": 85}, {"name": "Ece", "grade": 92}, {"name": "Can", "grade": 78}]
for s in sorted(students, key=lambda s: s["grade"], reverse=True):
    print(f"{s['name']:<5}{s['grade']:>4}")
print([s["name"] for s in students if s["grade"] >= 80])
