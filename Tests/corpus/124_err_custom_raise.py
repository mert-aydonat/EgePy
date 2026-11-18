def withdraw(balance, amount):
    if amount > balance:
        raise ValueError("insufficient funds")
    return balance - amount
print(withdraw(10, 3))
print(withdraw(10, 30))
