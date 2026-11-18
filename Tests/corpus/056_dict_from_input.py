n = int(input("Entries: "))
phone = {}
for _ in range(n):
    name, number = input().split(":")
    phone[name] = number
q = input("Look up: ")
print(phone.get(q, "not found"))
print(sorted(phone))
