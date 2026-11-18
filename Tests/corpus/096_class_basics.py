class Student:
    school = "EgeLise"
    def __init__(self, name, grade):
        self.name = name
        self.grade = grade
    def passed(self):
        return self.grade >= 50
    def __str__(self):
        return f"{self.name} ({self.grade})"
    def __repr__(self):
        return f"Student({self.name!r}, {self.grade})"
s = Student("Ada", 72)
print(s, repr(s), s.passed(), Student.school)
print([Student("B", 40), s])
