class Account:
    count = 0
    def __init__(self, owner, balance=0):
        self.owner = owner
        self._balance = balance
        Account.count += 1
    @property
    def balance(self):
        return self._balance
    def deposit(self, amount):
        if amount <= 0:
            raise ValueError("amount must be positive")
        self._balance += amount
a = Account("Ece", 10)
a.deposit(5)
b = Account("Can")
print(a.owner, a.balance, b.balance, Account.count)
try:
    a.deposit(-1)
except ValueError as e:
    print(e)
