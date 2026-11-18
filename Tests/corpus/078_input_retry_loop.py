while True:
    s = input("Enter an integer: ")
    try:
        n = int(s)
        break
    except ValueError:
        print("Not an integer:", repr(s))
print("Got", n)
