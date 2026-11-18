from dataclasses import dataclass
@dataclass(order=True)
class Point:
    x: int
    y: int = 0
pts = [Point(3, 1), Point(1, 2), Point(1, -1)]
print(sorted(pts))
print(Point(1) == Point(1, 0), Point(2, 3))
