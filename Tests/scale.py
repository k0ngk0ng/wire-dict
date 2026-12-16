import sys
from pathlib import Path

from fixtures import dictionary


def generate(root):
    sizes = [100_000 + 25_000 * i for i in range(9)]
    root.mkdir(parents=True, exist_ok=True)
    for i, size in enumerate(sizes):
        words = {f"term{n:07d}": f"<p>Book {i}, entry {n}. This is a sample phrase about a river.</p>" for n in range(size - 1)}
        words["harbor"] = f"A quiet haven near the lighthouse. 第{i + 1}本词典的避风港。"
        dictionary(root / f"Book{i}.mdx", f"Book {i}", words)


if __name__ == "__main__":
    generate(Path(sys.argv[1]))
