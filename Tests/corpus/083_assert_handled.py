def check_age(a):
    assert a >= 0, "age cannot be negative"
    return a
for a in (5, -1):
    try:
        print(check_age(a))
    except AssertionError as e:
        print("AssertionError:", e)
