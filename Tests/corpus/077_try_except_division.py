for d in (2, 0, "x"):
    try:
        print(10 / d)
    except ZeroDivisionError as e:
        print("cannot divide:", e)
    except TypeError as e:
        print("type problem:", e)
