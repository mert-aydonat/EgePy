class Animal:
    def __init__(self, name):
        self.name = name
    def speak(self):
        return "..."
    def intro(self):
        return f"{self.name} says {self.speak()}"
class Dog(Animal):
    def speak(self):
        return "Woof"
class Puppy(Dog):
    def speak(self):
        return super().speak() + " (tiny)"
for a in (Animal("x"), Dog("Rex"), Puppy("Bit")):
    print(a.intro(), isinstance(a, Dog))
