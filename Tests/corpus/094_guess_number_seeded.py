import random
random.seed(5)
secret = random.randint(1, 20)
tries = 0
while True:
    g = int(input("Guess: "))
    tries += 1
    if g < secret:
        print("higher")
    elif g > secret:
        print("lower")
    else:
        print("correct in", tries)
        break
