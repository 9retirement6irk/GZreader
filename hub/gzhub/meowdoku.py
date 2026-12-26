"""One cat per connected region, row and column. Cats cannot touch, even at a corner.
Keep the order of random draws in step with gzreader_meowdoku.lua for challenges.
"""


def _grow(n, rng):
    cols = list(range(n))
    for _ in range(128):
        rng.shuffle(cols)
        if all(abs(a - b) > 1 for a, b in zip(cols, cols[1:])):
            break
    else:
        return
    ids = rng.shuffle(list(range(n)))
    cells = [None] * (n * n)
    groups = [[] for _ in range(n)]
    edges = []
    answer = ["."] * len(cells)

    def add(i, g):
        cells[i] = str(g)
        groups[g].append(divmod(i, n))
        if i >= n:
            edges.append((i - n, g))
        if i + n < len(cells):
            edges.append((i + n, g))
        if i % n:
            edges.append((i - 1, g))
        if i % n < n - 1:
            edges.append((i + 1, g))

    for r, col in enumerate(cols):
        i = r * n + col
        answer[i] = "C"
        add(i, ids[r])

    # Each seed has a cat. The only way adding a square could give another
    # solution is if that solution puts a cat on the new square itself.
    def alternative(i, g):
        order = sorted((group for k, group in enumerate(groups) if k != g), key=len)
        row, col = divmod(i, n)
        occupied = [-10] * (n + 2)
        used = [False] * n
        occupied[row], used[col] = col, True

        def search(depth):
            if depth == len(order):
                return True
            for r, c in order[depth]:
                if used[c] or occupied[r] >= 0 or abs(occupied[r - 1] - c) < 2 or abs(occupied[r + 1] - c) < 2:
                    continue
                occupied[r], used[c] = c, True
                if search(depth + 1):
                    return True
                occupied[r], used[c] = -10, False
            return False

        return search(0)

    while edges:
        k = rng.pick(len(edges)) - 1
        i, g = edges[k]
        edges[k] = edges[-1]
        edges.pop()
        if cells[i] is None and not alternative(i, g):
            add(i, g)
    if None not in cells:
        return "".join(cells), "".join(answer)


def generate(n, seed, random):
    rng = random("meowdoku:" + str(seed))
    for attempt in range(64):
        if attempt == 63:  # Known good seed for both sizes if earlier layouts all leave holes.
            rng = random("meowdoku:5")
        result = _grow(n, rng)
        if result:
            return result
    raise ValueError("Meowdoku board size")


def reset(m):
    m.update(fill="." * len(m["regions"]), lives=3, score=m["bank"])


def done(m):
    return isinstance(m.get("regions"), str) and isinstance(m.get("fill"), str) and m["fill"].count("C") == m.get("n")


def move(m, name, i):
    """C is a found cat, X an excluded square, x a pencil mark. Only pencil marks can be rubbed out."""
    if done(m) or not m["lives"]:
        return None
    fill, n = list(m["fill"]), m["n"]
    if name == "hint":
        i = next(k for k, v in enumerate(m["answer"]) if v == "C" and fill[k] != "C")
        m["hints"] += 1
    else:
        if name not in ("mark", "cat") or type(i) is not int or not 1 <= i <= n * n:
            return None
        i -= 1
        if fill[i] in "XC":
            return None
    if name == "mark":
        fill[i] = "." if fill[i] == "x" else "x"
    elif m["answer"][i] != "C":
        m["lives"] -= 1
        fill[i] = "X"
    else:
        fill[i] = "C"
        if name != "hint":
            m["score"] += 25
        if m["auto"]:
            row, col = divmod(i, n)
            for j in range(n * n):
                r, c = divmod(j, n)
                if j != i and (r == row or c == col or m["regions"][i] == m["regions"][j]
                               or (abs(r - row) == 1 and abs(c - col) == 1)):
                    fill[j] = "X"
    m["fill"] = "".join(fill)
    return i + 1
