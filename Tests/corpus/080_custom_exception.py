class InsufficientFunds(Exception):
    def __init__(self, need):
        super().__init__(f"need {need} more")
        self.need = need
def withdraw(balance, amount):
    if amount > balance:
        raise InsufficientFunds(amount - balance)
    return balance - amount
try:
    print(withdraw(100, 30))
    print(withdraw(100, 130))
except InsufficientFunds as e:
    print("Error:", e, e.need)
