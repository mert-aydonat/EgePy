import random
random.seed(1)
pos = 0
path = []
for _ in range(15):
    pos += random.choice([-1, 1])
    path.append(pos)
print(path, max(path), min(path))
