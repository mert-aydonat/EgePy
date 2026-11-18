class Cart:
    def __init__(self):
        self.items = {}
    def remove(self, name):
        del self.items[name]
c = Cart()
c.items["tea"] = 2
c.remove("tea")
c.remove("tea")
