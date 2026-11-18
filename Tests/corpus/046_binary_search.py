def bsearch(arr, x):
    lo, hi = 0, len(arr) - 1
    while lo <= hi:
        mid = (lo + hi) // 2
        if arr[mid] == x:
            return mid
        if arr[mid] < x:
            lo = mid + 1
        else:
            hi = mid - 1
    return -1
arr = list(range(0, 100, 7))
for x in (0, 49, 50, 98):
    print(x, bsearch(arr, x))
