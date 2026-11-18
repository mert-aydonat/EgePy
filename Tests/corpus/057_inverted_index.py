docs = {1: "red apple", 2: "green apple", 3: "red car"}
index = {}
for doc_id, text in docs.items():
    for word in text.split():
        index.setdefault(word, []).append(doc_id)
for word in sorted(index):
    print(word, index[word])
