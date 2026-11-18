import random
random.seed(42)
print([random.randint(1, 100) for _ in range(10)])
print(random.random(), random.uniform(1, 2))
