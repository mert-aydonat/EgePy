class Stack:
    def __init__(self):
        self.items = []
    def push(self, x):
        self.items.append(x)
    def pop(self):
        return self.items.pop()
    def __len__(self):
        return len(self.items)
s = Stack()
for ch in "([{":
    s.push(ch)
print(len(s), s.pop(), s.pop(), len(s))
from collections import deque
q = deque([1, 2, 3]); q.append(4); q.appendleft(0)
print(q.popleft(), q.pop(), list(q))
