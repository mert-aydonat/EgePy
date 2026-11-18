import os
print(os.path.exists("nope.txt"))
try:
    open("nope.txt")
except FileNotFoundError as e:
    print("FileNotFoundError:", e.filename, e.strerror)
