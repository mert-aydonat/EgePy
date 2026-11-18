for w in ["Kayak", "level", "python", "A man a plan a canal Panama"]:
    clean = "".join(ch.lower() for ch in w if ch.isalnum())
    print(f"{w!r}: {clean == clean[::-1]}")
