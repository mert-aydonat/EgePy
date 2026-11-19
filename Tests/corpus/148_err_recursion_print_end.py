def stars(n):
    print('*', end='')
    return stars(n + 1)
stars(0)
