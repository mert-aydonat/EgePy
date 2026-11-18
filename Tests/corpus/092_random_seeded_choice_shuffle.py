import random
random.seed(2024)
deck = [r + s for s in "♠♥" for r in "AKQJ"]
random.shuffle(deck)
print(deck)
print(random.choice(deck), random.sample(range(50), 5))
