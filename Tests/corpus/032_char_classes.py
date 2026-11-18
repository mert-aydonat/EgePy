for ch in "aZ5 _!ç":
    print(repr(ch), ch.isalpha(), ch.isdigit(), ch.isspace(), ch.isupper(), ch.isalnum())
print("123".isdigit(), "12.3".isdigit(), "abc".isidentifier(), "".isalpha())
