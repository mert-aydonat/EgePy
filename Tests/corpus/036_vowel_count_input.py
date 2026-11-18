s = input("Text: ").lower()
vowels = "aeıioöuü"
n = sum(1 for ch in s if ch in vowels)
print("vowels:", n)
print("consonants:", sum(1 for ch in s if ch.isalpha() and ch not in vowels))
