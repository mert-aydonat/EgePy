import random
random.seed(7)
wins = 0
for game in range(5):
    a, b = random.randint(1, 6), random.randint(1, 6)
    result = "win" if a > b else ("tie" if a == b else "lose")
    wins += result == "win"
    print(f"game {game + 1}: {a} vs {b} -> {result}")
print("wins:", wins)
