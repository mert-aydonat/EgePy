def add_item(item, bucket=[]):
    bucket.append(item)
    return bucket
print(add_item(1), add_item(2))
def add_item_safe(item, bucket=None):
    bucket = [] if bucket is None else bucket
    bucket.append(item)
    return bucket
print(add_item_safe(1), add_item_safe(2))
