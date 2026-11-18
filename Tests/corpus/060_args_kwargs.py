def total(*nums, **opts):
    s = sum(nums)
    if opts.get("double"):
        s *= 2
    return s, len(nums), sorted(opts)
print(total(1, 2, 3))
print(total(4, 5, double=True, label="x"))
vals = [1, 2]
print(total(*vals, **{"double": False}))
