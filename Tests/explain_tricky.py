"""Tricky error programs: situations where a careless rule would say something
wrong. card=False means the only right answer is no card (traceback alone).
Run with Tests/explain_suite.py.
"""
from explain_suite import C

CASES = []


def add(*a, **k):
    CASES.append(C(*a, **k))


# ----------------------------------------------------------------- K1: the user's own raise
cat = "user-raise"
add("raise_index_custom", "raise IndexError('custom problem')\n", card=False, cat=cat)
add("raise_index_python_text", "raise IndexError('list index out of range')\n", card=False, cat=cat)
add("raise_key", "raise KeyError('token')\n", card=False, cat=cat)
add("raise_name_python_text", "raise NameError(\"name 'x' is not defined\")\n", card=False, cat=cat)
add("raise_name_with_name", "raise NameError(\"name 'x' is not defined\", name='x')\n", card=False, cat=cat)
add("raise_type_python_text", "raise TypeError(\"unsupported operand type(s) for +: 'int' and 'str'\")\n", card=False, cat=cat)
add("raise_zero", "raise ZeroDivisionError('division by zero')\n", card=False, cat=cat)
add("raise_recursion", "raise RecursionError('maximum recursion depth exceeded')\n", card=False, cat=cat)
add("raise_file_not_found", "raise FileNotFoundError(2, 'No such file or directory', 'data.txt')\n", card=False, cat=cat)
add("raise_module", "raise ModuleNotFoundError(\"No module named 'numpyy'\", name='numpyy')\n", card=False, cat=cat)
add("raise_attribute_with_obj", "raise AttributeError(\"'list' object has no attribute 'x'\", name='x', obj=[])\n",
    card=False, cat=cat)
add("raise_value_python_text", "raise ValueError(\"invalid literal for int() with base 10: 'x'\")\n", card=False, cat=cat)
add("raise_unbound", "raise UnboundLocalError(\"cannot access local variable 'c' where it is not associated with a value\")\n",
    card=False, cat=cat)
add("raise_syntax_at_runtime", "raise SyntaxError(\"expected ':'\")\n", card=False, cat=cat)
add("raise_in_function", """
def withdraw(balance, amount):
    if amount > balance:
        raise ValueError("insufficient funds")
    return balance - amount
withdraw(10, 30)
""", card=False, cat=cat)
add("raise_from_chain", """
try:
    {}["a"]
except KeyError as e:
    raise ValueError("bad config") from e
""", card=False, cat=cat)
add("raise_in_getitem", """
class Box:
    def __getitem__(self, i):
        raise IndexError("box index out of range")
b = Box()
print(b[3])
""", card=False, cat=cat)
add("raise_pop_lookalike", """
class Stack:
    def pop(self):
        raise IndexError("pop from empty list")
Stack().pop()
""", card=False, cat=cat)
add("raise_custom_exception", "class Oops(Exception):\n    pass\nraise Oops('x')\n", card=False, cat=cat)
add("raise_assert", "assert 1 == 2, 'math broke'\n", card=False, cat=cat)

# ----------------------------------------------------------------- K3: raised inside library code
cat = "library"
add("lib_random_choice_empty", "import random\nitems = []\nprint(random.choice(items))\n", card=False, cat=cat)
add("lib_statistics_mean_empty", "import statistics\nprint(statistics.mean([]))\n", card=False, cat=cat)
add("lib_json_bad", "import json\njson.loads('{bad}')\n", card=False, cat=cat)
add("lib_strptime", "from datetime import datetime\ndatetime.strptime('05/01/2024', '%Y-%m-%d')\n", card=False, cat=cat)
add("lib_os_environ_key", "import os\nprint(os.environ['EGEPY_SURELY_NOT_SET_42'])\n", card=False, cat=cat)
add("lib_join_ints", "print(', '.join([1, 2]))\n", card=False, cat=cat)
add("lib_sorted_mixed", "print(sorted([3, 'a', 1]))\n", card=False, cat=cat)
add("lib_max_empty", "print(max([]))\n", card=False, cat=cat)
add("lib_sum_strings", "print(sum(['a', 'b']))\n", card=False, cat=cat)
add("lib_factorial_negative", "import math\nprint(math.factorial(-1))\n", card=False, cat=cat)
add("lib_fraction_zero", "from fractions import Fraction\nprint(Fraction(1, 0))\n", card=False, cat=cat)
add("lib_decimal_zero", "from decimal import Decimal\nprint(Decimal(1) / Decimal(0))\n", card=False, cat=cat)
add("lib_shutil_copy_missing", "import shutil\nshutil.copy('no_such_source.txt', 'copy.txt')\n",
    has=["'no_such_source.txt'", "raised inside `shutil.py`", "line 2 of your code"], cat=cat)
add("lib_pathlib_read_missing", "from pathlib import Path\nprint(Path('missing.txt').read_text())\n",
    has=["'missing.txt'", "raised inside"], cat=cat)
add("lib_calls_user_key_function", """
def key(person):
    return person["age"]
people = [{"age": 3}, {"name": "x"}]
print(sorted(people, key=key))
""", has=["`person`", "'age'", "'name'"], cat=cat)
add("lib_map_user_function", """
def half(n):
    return 10 / n
print(list(map(half, [5, 2, 0])))
""", has=["`n` is 0"], cat=cat)

# ----------------------------------------------------------------- user classes and built-in subclasses
cat = "user-types"
add("subclass_list_index", "class L(list):\n    pass\nx = L([1])\nprint(x[5])\n", card=False, cat=cat)
add("subclass_dict_key", "class D(dict):\n    pass\nd = D(a=1)\nprint(d['b'])\n", card=False, cat=cat)
add("ordereddict_key", "from collections import OrderedDict\nd = OrderedDict(a=1)\nprint(d['b'])\n", card=False, cat=cat)
add("getitem_uses_attribute", """
class Box:
    def __init__(self):
        self.items = [1, 2]
    def __getitem__(self, i):
        return self.items[i]
print(Box()[5])
""", card=False, cat=cat)
add("add_returns_notimplemented", """
class V:
    def __add__(self, other):
        return NotImplemented
print(V() + 1)
""", card=False, cat=cat)
add("property_missing_attribute", """
class C:
    @property
    def size(self):
        return self._size
print(C().size)
""", card=False, cat=cat)
add("method_missing_attribute", """
class Cart:
    def total(self):
        return self.prices
print(Cart().total())
""", card=False, cat=cat)
add("eq_in_list_remove", """
class Weird:
    def __eq__(self, other):
        print("EQ RAN")
        return False
items = [Weird()]
items.remove(3)
""", card=False, cat=cat)
add("dict_with_object_keys", """
class K:
    def __hash__(self):
        return 1
    def __eq__(self, other):
        print("EQ RAN")
        return False
d = {K(): 1}
print(d[5])
""", card=False, cat=cat)
add("init_missing_argument", """
class Car:
    def __init__(self, name):
        self.name = name
Car()
""", card=False, cat=cat)
add("method_wrong_arguments", """
class C:
    def go(self, n):
        return n
C().go()
""", card=False, cat=cat)
add("str_subclass_add", "class S(str):\n    pass\nprint(S('a') + 1)\n", card=False, cat=cat)

# ----------------------------------------------------------------- subscripts: which one failed?
cat = "which-subexpression"
add("index_second_of_two", "a = [1, 2, 3]\nb = [4]\ni = 1\nprint(a[i] + b[i])\n",
    has=["`b`", "1 item", "0 to 0", "is 1"], no=["`a` has"], cat=cat)
add("index_inner_of_nested", "a = [10, 20]\nb = [0, 1]\nprint(a[b[5]])\n",
    has=["`b`", "2 items", "is 5"], no=["`a` has"], cat=cat)
add("index_outer_of_nested", "a = [10, 20]\nb = [0, 7]\nprint(a[b[1]])\n",
    has=["`a`", "2 items", "is 7"], cat=cat)
add("index_matrix_row", "m = [[1, 2], [3, 4]]\nprint(m[2][0])\n", has=["`m`", "2 items", "is 2"], cat=cat)
add("index_matrix_column", "m = [[1, 2], [3, 4]]\nprint(m[1][5])\n", has=["`m[1]`", "2 items", "is 5"], cat=cat)
add("index_negative", "a = [1, 2, 3]\nprint(a[-4])\n", has=["`a`", "3 items", "-3 to -1", "is -4"], cat=cat)
add("index_computed", "a = [1, 2, 3]\ni = 2\nprint(a[i + 1])\n", has=["`a`", "is 3", "`i + 1` is 3"], cat=cat)
add("index_len", "a = [1, 2, 3]\nprint(a[len(a)])\n", has=["`a`", "is 3", "length of `a`"], cat=cat)
add("index_tuple", "t = (1, 2)\nprint(t[2])\n", has=["tuple", "`t`", "2 items"], cat=cat)
add("index_string", "w = 'hey'\nprint(w[3])\n", has=["string", "`w`", "3 items", "0 to 2"], cat=cat)
add("index_range", "r = range(3)\nprint(r[5])\n", has=["range", "`r`", "3 items"], cat=cat)
add("index_empty_list", "a = []\nprint(a[0])\n", has=["`a`", "empty"], cat=cat)
add("index_in_fstring", "a = [1]\nprint(f'value: {a[3]}')\n", has=["`a`", "1 item", "is 3"], cat=cat)
add("index_in_comprehension", "a = [1, 2]\nprint([a[i] for i in range(4)])\n", card=None, has=["`a`", "2 items", "is 2"], cat=cat)
add("index_in_lambda", "get = lambda v: v[3]\nprint(get([1]))\n", has=["`v`", "1 item", "is 3"], cat=cat)
add("index_multiline", "a = [1, 2]\nb = [5]\nx = (a[1] +\n     b[2])\n", has=["`b`", "1 item", "is 2"], no=["`a` has"], cat=cat)
add("index_walrus", "a = [1]\nprint(a[(i := 4)])\n", card=False, cat=cat)
add("index_from_call", "def pos():\n    return 9\na = [1]\nprint(a[pos()])\n", card=False, cat=cat)
add("index_call_result_container", "def get():\n    return [1]\nprint(get()[3])\n", card=False, cat=cat)
add("index_after_mutation", "a = [1, 2, 3]\nprint(a.pop() + a[2])\n", has=["`a`", "2 items", "is 2"], cat=cat)
add("index_store", "a = [1, 2]\na[2] = 5\n", has=["`a`", "2 items", "append"], cat=cat)
add("index_delete", "a = [1]\ndel a[3]\n", has=["`a`", "1 item"], cat=cat)
add("index_conditional", "a = [1]\nb = []\nok = False\nprint(a[0] if ok else b[0])\n", has=["`b`", "empty"], cat=cat)
add("pop_empty", "stack = []\nstack.pop()\n", has=["`stack`", "empty list"], cat=cat)
add("pop_index", "a = [1, 2]\na.pop(5)\n", has=["`a`", "2 items", "index 5"], cat=cat)
add("pop_from_call", "def get():\n    return []\nget().pop()\n", card=False, cat=cat)
add("index_global_in_function", "data = [1]\ndef show():\n    return data[4]\nshow()\n", has=["`data`", "1 item", "is 4"], cat=cat)
add("index_shadowed_len", "len = lambda x: 10\na = [1]\nprint(a[len(a)])\n", card=False, cat=cat)

# ----------------------------------------------------------------- dictionaries / sets
cat = "keys"
add("key_basic", "ages = {'ali': 20}\nprint(ages['ece'])\n", has=["`ages`", "'ece'", "'ali'"], cat=cat)
add("key_second_dict", "d1 = {'a': 1}\nd2 = {'b': 2}\nprint(d1['a'] + d2['a'])\n", has=["`d2`", "'a'", "'b'"], no=["`d1`"], cat=cat)
add("key_type_mismatch", "d = {1: 'one'}\nprint(d['1'])\n", has=["`d`", "'1'", "Its keys are: 1"], cat=cat)
add("key_trailing_space", "d = {'ali': 1}\nk = 'ali '\nprint(d[k])\n", has=["'ali '", "'ali'"], cat=cat)
add("key_case", "d = {'Ali': 1}\nprint(d['ali'])\n", has=["'ali'", "'Ali'"], cat=cat)
add("key_tuple", "grid = {(0, 0): 'x'}\nprint(grid[(1, 2)])\n", has=["(1, 2)", "(0, 0)"], cat=cat)
add("key_nested_inner", "d = {'a': {'x': 1}}\nprint(d['a']['y'])\n", has=["`d['a']`", "'y'", "'x'"], cat=cat)
add("key_empty_dict", "d = {}\nprint(d['k'])\n", has=["`d`", "'k'", "empty"], cat=cat)
add("key_many_keys", "d = {i: i for i in range(20)}\nprint(d[99])\n", has=["`d`", "99", "and 12 more"], cat=cat)
add("key_augassign", "counts = {}\ncounts['a'] += 1\n", has=["`counts`", "'a'"], cat=cat)
add("key_delete", "d = {'a': 1}\ndel d['b']\n", has=["`d`", "'b'", "del"], cat=cat)
add("key_dict_pop", "d = {'a': 1}\nd.pop('b')\n", has=["`d`", "'b'", "pop"], cat=cat)
add("key_set_remove", "s = {1, 2}\ns.remove(5)\n", has=["set", "`s`", "5", "discard"], no=["dictionary"], cat=cat)
add("key_popitem_empty", "d = {}\nd.popitem()\n", card=False, cat=cat)
add("key_from_call", "def table():\n    return {}\nprint(table()['a'])\n", card=False, cat=cat)
add("key_computed_key", "d = {'ab': 1}\nk = 'a'\nprint(d[k + 'c'])\n", card=True, has=["'ac'", "'ab'"], cat=cat)
add("key_in_function_param", "def age(people, name):\n    return people[name]\nage({'a': 1}, 'b')\n",
    has=["`people`", "'b'", "'a'"], cat=cat)
add("key_bool_vs_int", "d = {0: 'zero'}\nprint(d[None])\n", has=["None", "Its keys are: 0"], cat=cat)
add("key_counter", "from collections import Counter\nc = Counter('ab')\nc.pop('z')\n", card=False, cat=cat)
add("key_defaultdict_missing_pop", "from collections import defaultdict\nd = defaultdict(int)\nd.pop('z')\n", card=False, cat=cat)

# ----------------------------------------------------------------- names
cat = "names"
add("name_typo_python_suggests", "total = 1\nprint(totl)\n", card=False, cat=cat)
add("name_builtin_typo", "pritn('hi')\n", card=False, cat=cat)
add("name_true_typo", "flag = Ture\n", card=False, cat=cat)   # Python itself suggests nothing here
add("name_module_not_imported", "print(math.sqrt(4))\n", card=False, cat=cat)
add("name_defined_later", "print(value)\nvalue = 3\n", has=["`value`", "Line 2 creates"], cat=cat)
add("name_defined_later_in_if", "print(value)\nif True:\n    value = 3\n", has=["`value`", "Line 3 creates"], cat=cat)
add("name_only_local_elsewhere", "def f():\n    secret = 1\n    return secret\nprint(secret)\n",
    has=["`secret` exists only inside the function `f` (line 2)", "line 4 is outside"], no=["comes later"], cat=cat)
add("name_function_before_global", "def show():\n    return total\nshow()\ntotal = 5\n", has=["`total`"], no=["comes later"], cat=cat)
add("name_deleted_at_module", "x = 1\ndel x\nprint(x)\n", has=["`x`"], no=["comes later"], cat=cat)
add("name_comprehension_variable", "squares = [n * n for n in range(3)]\nprint(n)\n", has=["`n`"], no=["comes later"], cat=cat)
add("name_defined_earlier_and_later", "if False:\n    v = 1\nprint(v)\nv = 2\n", card=False, cat=cat)
add("name_in_fstring", "print(f'{nmae}')\n", card=False, cat=cat)
add("name_in_default_argument", "def f(x=undefined_default):\n    return x\n", card=False, cat=cat)
add("name_class_body", "class C:\n    y = z + 1\n", card=False, cat=cat)
add("free_variable", """
def outer():
    def inner():
        return y
    r = inner()
    y = 1
    return r
outer()
""", has=["`inner`", "`y`", "`outer`"], no=["comes later", "line 5"], cat=cat)
add("name_global_statement", "def f():\n    global g\n    return g\nf()\n", card=False, cat=cat)
add("name_in_user_module", "import helper\nhelper.run()\n", files={"helper.py": "def run():\n    return missing_thing\n"}, card=False, cat=cat)

# ----------------------------------------------------------------- unbound locals
cat = "unbound"
add("unbound_augassign_global", "count = 0\ndef bump():\n    count += 1\nbump()\n",
    has=["`bump`", "`count`", "line 3", "global count"], cat=cat)
add("unbound_read_before_assign", "def f():\n    print(x)\n    x = 1\nf()\n", has=["`f`", "`x`", "line 3", "line 2"], no=["global x"], cat=cat)
add("unbound_branch_not_taken", "def f(flag):\n    if flag:\n        r = 1\n    return r\nf(False)\n", has=["`r`", "line 3", "line 4"], cat=cat)
add("unbound_after_del", "def f():\n    x = 1\n    del x\n    return x\nf()\n", has=["`x`", "del x"], no=["global"], cat=cat)
add("unbound_loop_never_ran", "def f():\n    for i in []:\n        pass\n    return i\nf()\n", has=["`i`", "line 2"], cat=cat)
add("unbound_nested_augassign", "def outer():\n    n = 0\n    def inner():\n        n += 1\n    inner()\nouter()\n",
    has=["`inner`", "`n`"], cat=cat)
add("unbound_global_exists_note", "total = 10\ndef f():\n    print(total)\n    total = 5\nf()\n", has=["global total"], cat=cat)
add("unbound_except_name", "def f():\n    try:\n        x = int('a')\n    except ValueError:\n        pass\n    return x\nf()\n",
    has=["`x`", "line 3"], cat=cat)

# ----------------------------------------------------------------- TypeError
cat = "types"
add("type_str_plus_int", "age = 20\nprint('I am ' + age)\n", has=["`age` (20)", "an integer (int)", "str(age)"], no=["int('I am '"], cat=cat)
add("type_int_plus_str", "n = 5\ns = 'x'\nprint(n + s)\n", has=["`n` (5)", "`s` ('x')"], cat=cat)
add("type_numeric_text_plus_int", "age = '17'\nprint(age + 1)\n", has=["`age` ('17')", "int(age)"], cat=cat)
add("type_decimal_text", "p = '2.5'\nprint(p + 1)\n", has=["float(p)"], cat=cat)
add("type_none_plus_int", "def f():\n    pass\nprint(f() + 1)\n", card=False, cat=cat)
add("type_none_variable_plus", "x = None\nprint(x + 1)\n", has=["None", "`x`"], cat=cat)
add("type_list_plus_int", "a = [1]\nprint(a + 1)\n", card=False, cat=cat)
add("type_augassign_str", "total = 0\ntotal += 'five'\n", has=["`total` (0)", "'five'"], cat=cat)
add("type_augassign_attribute", "class C:\n    pass\nc = C()\nc.n = 'a'\nc.n += 1\n", card=False, cat=cat)
add("type_augassign_subscript", "d = {'k': 'a'}\nd['k'] += 1\n", card=False, cat=cat)
add("type_second_binop_unknown", "a = 1\nc = (a + 1) * {}\n", card=False, cat=cat)
add("type_str_times_str", "print('ab' * 'c')\n", has=["`'c'`", "a string (str)"], no=["int('c')"], cat=cat)
add("type_list_times_float", "x = [1]\ny = 2.5\nprint(x * y)\n", has=["`x * y`", "2.5"], cat=cat)
add("type_str_minus_str", "print('ab' - 'b')\n", card=False, cat=cat)
add("type_call_int", "n = 3\nprint(n(2))\n", has=["`n` (3)", "not a function"], cat=cat)
add("type_call_constant", "x = 1\nprint(2(x + 1))\n", card=False, cat=cat)
add("type_shadowed_builtin_list", "list = [1, 2]\nprint(list((3, 4)))\n", has=["hides Python's built-in"], cat=cat)
add("type_call_none", "x = None\nx()\n", has=["None", "not a function"], cat=cat)
add("type_call_second", "f = print\nn = 3\nf(n(2))\n", has=["`n`"], no=["`f`"], cat=cat)
add("type_args_missing", "def area(w, h):\n    return w * h\narea(3)\n", has=["def area(w, h)", "missing 1 required positional argument: 'h'"], cat=cat)
add("type_args_too_many", "def area(w, h):\n    return w * h\narea(1, 2, 3)\n", has=["takes 2 positional arguments but 3 were given"], no=["self", "method"], cat=cat)
add("type_args_unexpected_keyword", "def f(a):\n    return a\nf(b=1)\n", has=["unexpected keyword argument 'b'"], cat=cat)
add("type_args_starred", "def f(a, b):\n    return a\nargs = [1]\nf(*args)\n", card=False, cat=cat)
add("type_args_lambda", "f = lambda a: a\nf()\n", card=False, cat=cat)
add("type_args_builtin", "print(len([1], [2]))\n", card=False, cat=cat)
add("type_args_method", "class C:\n    def go(self, n):\n        return n\nC.go(5)\n", card=False, cat=cat)
add("type_compare_str_int", "x = '7'\nprint(x > 3)\n", has=["`x`", "a string (str)", "an integer (int)", "int(x)"], cat=cat)
add("type_compare_list_int", "print([1] < 3)\n", card=False, cat=cat)
add("type_compare_none", "x = None\nprint(x < 1)\n", has=["None"], cat=cat)
add("type_compare_chain", "print(1 < 2 < 'a')\n", has=["`2 < 'a'`"], cat=cat)
add("type_compare_in_sorted", "print(sorted([1, 'a']))\n", card=False, cat=cat)
add("type_len_int", "n = 1234\nprint(len(n))\n", has=["`n` (1234)", "len(str(n))"], cat=cat)
add("type_len_none", "x = None\nprint(len(x))\n", card=False, cat=cat)
add("type_len_float", "x = 2.5\nprint(len(x))\n", has=["a decimal number (float)"], no=["digits"], cat=cat)
add("type_len_shadowed", "len = 5\nprint(len([1]))\n", has=["hides Python's built-in"], cat=cat)
add("type_for_over_int", "n = 5\nfor i in n:\n    print(i)\n", has=["`n` (5)", "range(n)"], cat=cat)
add("type_for_over_none", "x = None\nfor i in x:\n    pass\n", has=["None"], no=["range(x)"], cat=cat)
add("type_in_int", "print(3 in 5)\n", card=False, cat=cat)
add("type_unpack_int", "a, b = 5\n", card=False, cat=cat)
add("type_str_item_assignment", "s = 'abc'\ns[0] = 'x'\n", has=["`s` ('abc')", "immutable"], cat=cat)
add("type_tuple_item_assignment", "t = (1, 2)\nt[0] = 5\n", has=["`t` ((1, 2))", "list(t)"], cat=cat)
add("type_list_index_str", "a = [1, 2]\ni = '1'\nprint(a[i])\n", has=["`i` ('1')", "int(i)"], cat=cat)
add("type_list_index_float", "a = [1, 2]\nprint(a[1.0])\n", has=["1.0", "int(1.0)"], cat=cat)
add("type_string_index_str", "s = 'abc'\nprint(s['b'])\n", card=False, cat=cat)
add("type_none_subscript", "x = None\nprint(x[0])\n", has=["`x` is None"], cat=cat)
add("type_int_subscript", "n = 5\nprint(n[0])\n", has=["`n` (5)", "an integer (int)"], cat=cat)
add("type_function_subscript", "def f():\n    pass\nprint(f[0])\n", card=False, cat=cat)
add("type_unhashable_key", "d = {}\nd[[1]] = 2\n", card=False, cat=cat)
add("type_int_of_none", "int(None)\n", card=False, cat=cat)
add("type_percent_format", "print('%d' % 'x')\n", card=False, cat=cat)

# ----------------------------------------------------------------- ValueError
cat = "values"
add("value_int_word", "n = int('twelve')\n", has=["'twelve'"], cat=cat)
add("value_int_decimal", "n = int('4.5')\n", has=["'4.5'", "float('4.5')"], cat=cat)
add("value_int_empty", "n = int('')\n", has=["''", "empty"], cat=cat)
add("value_int_spaces", "n = int('   ')\n", has=["only spaces"], cat=cat)
add("value_int_from_input", "n = int(input('Number: '))\n", inputs=["abc"], has=["'abc'"], cat=cat)
add("value_int_hex_text", "n = int('0x1A')\n", has=["'0x1A'"], no=["decimal number"], cat=cat)
add("value_int_base_two", "n = int('5', 2)\n", card=False, cat=cat)
add("value_int_shadowed", "def int(x):\n    raise ValueError('mine')\nint('5')\n", card=False, cat=cat)
add("value_float_comma", "x = float('3,14')\n", has=["'3,14'", "'3.14'"], cat=cat)
add("value_float_word", "x = float('abc')\n", has=["'abc'"], no=["dot"], cat=cat)
add("value_unpack_too_many_list", "a, b = [1, 2, 3]\n", has=["`a, b`", "2 names", "3 items"], cat=cat)
add("value_unpack_not_enough", "a, b, c = (1, 2)\n", has=["3 names", "2 items"], cat=cat)
add("value_unpack_string", "x, y = 'abc'\n", has=["2 names", "3 items"], cat=cat)
add("value_unpack_from_call", "def f():\n    return [1, 2, 3]\na, b = f()\n", card=False, cat=cat)
add("value_unpack_in_for_not_enough", "for a, b in [(1, 2), (3,)]:\n    pass\n", has=["2 names", "current item of the loop has 1 value"], cat=cat)
add("value_unpack_in_for_too_many", "for a, b in [(1, 2, 3)]:\n    pass\n", card=False, cat=cat)
add("value_remove_missing", "items = [1, 2]\nitems.remove(4)\n", has=["4", "`items`", "[1, 2]"], cat=cat)
add("value_index_missing", "items = ['a']\nitems.index('b')\n", has=["'b'", "`items`"], cat=cat)
add("value_str_index_missing", "'abc'.index('z')\n", card=False, cat=cat)
add("value_sqrt_negative", "import math\nx = -4\nprint(math.sqrt(x))\n", has=["`math.sqrt()`", "-4", "≥ 0"], cat=cat)
add("value_log_zero", "import math\nprint(math.log(0))\n", has=["`math.log()`", "0", "> 0"], cat=cat)
add("value_log_two_args", "import math\nprint(math.log(-1, 10))\n", card=False, cat=cat)
add("value_two_math_calls", "import math\nx = -4\nprint(math.sqrt(abs(x)) + math.log(x))\n", has=["`math.log()`", "-4"], no=["`math.sqrt()` only"], cat=cat)
add("value_acos", "import math\nprint(math.acos(2))\n", has=["`math.acos()`", "-1 to 1", "2"], cat=cat)
add("value_date", "import datetime\ndatetime.date(2024, 13, 1)\n", card=False, cat=cat)

# ----------------------------------------------------------------- attributes
cat = "attributes"
add("attr_list_push", "names = []\nnames.push(1)\n", card=False, cat=cat)
add("attr_list_apend", "names = ['a']\nnames.apend('b')\n", card=False, cat=cat)
add("attr_str_lenght", "s = 'abc'\nprint(s.lenght)\n", card=False, cat=cat)
add("attr_none_from_sort", "x = [3, 1].sort()\nx.append(2)\n", has=["`x` is None", "`append`"], no=["sort"], cat=cat)
add("attr_dict_dot_key", "d = {'name': 'Ada'}\nprint(d.name)\n", has=["`d` is a dictionary", "'name' is one of its keys", "`d['name']`"], cat=cat)
add("attr_module_missing", "import math\nprint(math.squareroot(4))\n", card=False, cat=cat)
add("attr_set_on_str", "s = 'x'\ns.color = 'red'\n", has=["`s` ('x')", "can't be added"], no=["dir("], cat=cat)
add("attr_user_object", "class P:\n    pass\np = P()\nprint(p.age)\n", card=False, cat=cat)
add("attr_on_method", "s = 'abc'\nprint(s.upper.lower())\n", card=False, cat=cat)
add("attr_on_call_result", "def f():\n    return 5\nprint(f().real.foo)\n", card=False, cat=cat)
add("attr_two_on_line", "a = 'x'\nb = 5\nprint(a.upper(), b.upper())\n", card=False, cat=cat)
add("attr_shadowed_module_file", "import random\nprint(random.randint(1, 2))\n", files={"random.py": "import random\nrandom.randint(1, 2)\n"},
    card=False, cat=cat)     # Python's own message names random.py and says to rename it
add("attr_int_append", "n = 5\nn.append(1)\n", card=False, cat=cat)

# ----------------------------------------------------------------- zero division
cat = "zero"
add("zero_divide_by_variable", "a, b = 4, 0\nprint(a / b)\n", has=["`b` is 0"], cat=cat)
add("zero_second_division", "a, b = 4, 0\nprint(a / 2 + a / b)\n", has=["`b` is 0"], no=["`2` is 0"], cat=cat)
add("zero_len_empty", "values = []\nprint(sum(values) / len(values))\n", has=["`len(values)` is 0", "`values` is empty"], cat=cat)
add("zero_floor", "print(7 // 0)\n", has=["`7 // 0` divides by 0"], cat=cat)
add("zero_modulo", "n = 0\nprint(10 % n)\n", has=["`n` is 0", "remainder"], cat=cat)
add("zero_float", "x = 0.0\nprint(1.5 / x)\n", has=["`x` is 0"], cat=cat)
add("zero_difference", "a = b = 3\nprint(10 / (a - b))\n", has=["`a - b` is 0"], cat=cat)
add("zero_augassign", "x = 5\nx /= 0\n", has=["divides by 0"], cat=cat)
add("zero_negative_power", "print(0.0 ** -1)\n", has=["negative power", "-1"], cat=cat)
add("zero_int_negative_power", "b = 0\nprint(b ** -2)\n", has=["negative power", "-2"], cat=cat)
add("zero_divmod", "print(divmod(5, 0))\n", has=["`divmod(5, 0)`", "written directly in the code"], no=["`0` is not 0"], cat=cat)
add("zero_divmod_float", "print(divmod(5.0, 0))\n", has=["`divmod(5.0, 0)`"], cat=cat)
add("zero_len_of_call", "def items():\n    return []\nprint(10 / len(items()))\n", card=False, cat=cat)
add("zero_in_function", "def avg(xs):\n    return sum(xs) / len(xs)\navg([])\n", has=["`xs` is empty"], cat=cat)

# ----------------------------------------------------------------- recursion
cat = "recursion"
add("rec_self", "def f(n):\n    return f(n + 1)\nf(0)\n", has=["`f`", "called itself", "1000"], cat=cat)
add("rec_mutual", "def even(n):\n    return odd(n - 1)\ndef odd(n):\n    return even(n - 1)\neven(5)\n",
    has=["`even`", "`odd`", "each other"], no=["called itself"], cat=cat)
add("rec_three", "def a(n):\n    return b(n)\ndef b(n):\n    return c(n)\ndef c(n):\n    return a(n)\na(1)\n",
    has=["`a`", "`b`", "`c`"], cat=cat)
add("rec_through_repr", "class N:\n    def __repr__(self):\n        return repr(self)\nprint(repr(N()))\n", card=False, cat=cat)
add("rec_through_map", "def f(x):\n    return list(map(f, [x]))\nf(1)\n", card=False, cat=cat)
add("rec_low_limit", "import sys\nsys.setrecursionlimit(100)\ndef f(n):\n    return f(n + 1)\nf(0)\n", has=["`f`", "100"], cat=cat)
add("rec_last_argument", "def countdown(n):\n    return countdown(n - 2)\ncountdown(10)\n", has=["`countdown`", "n = "], cat=cat)

# ----------------------------------------------------------------- files
cat = "files"
add("file_missing_relative", "open('nothere.txt')\n", has=["'nothere.txt'", "folder of your .py file"], cat=cat)
add("file_lists_folder", "open('score.csv')\n", files={"scores.csv": "a,b\n"}, has=["'score.csv'", "'scores.csv'"], no=["Did you mean"], cat=cat)
add("file_write_missing_folder", "open('reports/out.txt', 'w')\n", has=["'reports'", "does not exist"], cat=cat)
add("file_absolute_missing", "open('/no/such/place.txt')\n", has=["'/no/such'"], cat=cat)
add("file_after_chdir", "import os, tempfile\nos.chdir(tempfile.gettempdir())\nopen('nothere_xyz.txt')\n",
    has=["'nothere_xyz.txt'"], no=["folder of your .py file"], cat=cat)
add("file_listdir_missing", "import os\nos.listdir('no_such_folder')\n", has=["'no_such_folder'"], cat=cat)
add("file_remove_missing", "import os\nos.remove('gone.txt')\n", has=["'gone.txt'"], cat=cat)
add("file_empty_name", "open('')\n", card=False, cat=cat)
add("file_rename_two_names", "import os\nos.rename('a.txt', 'b.txt')\n", card=False, cat=cat)

# ----------------------------------------------------------------- modules
cat = "modules"
add("module_typo_of_package", "import numpyy\n", has=["`numpyy`", "not installed"], no=["Install", "numpy`?"], cat=cat)
add("module_unknown", "import zzqqxxv\n", has=["`zzqqxxv`"], no=["Install"], cat=cat)
add("module_known_package", "import requests\n", has=["`requests`", "Manage Packages", "Install requests"], cat=cat)
add("module_stdlib_typo", "import mathh\n", has=["`mathh`"], no=["Install", "math`?"], cat=cat)
add("module_json_submodule", "import json.foox\n", has=["`json`", "`json.foox`"], cat=cat)
add("module_os_not_package", "import os.pathx\n", card=False, cat=cat)
add("module_case_mismatch", "import helper\n", files={"Helper.py": "x = 1\n"}, has=["`Helper.py`", "case-sensitive"], cat=cat)
add("module_from_import_name", "from math import sqrtt\n", card=False, cat=cat)
add("module_in_user_module", "import tools\n", files={"tools.py": "import zzqqxxv\n"}, has=["`zzqqxxv`"], cat=cat)
add("module_inside_function", "def load():\n    import zzqqxxv\nload()\n", has=["`zzqqxxv`"], cat=cat)

# ----------------------------------------------------------------- syntax
cat = "syntax"
add("syn_if_colon", "x = 5\nif x > 3\n    print(x)\n", has=["line 2", "colon"], cat=cat)
add("syn_def_colon", "def f()\n    return 1\n", has=["line 1", "colon"], cat=cat)
add("syn_dict_missing_colon", "d = {'a' 1}\n", card=None, no=["Separate the values with a comma"], cat=cat)
add("syn_lambda_missing_colon", "f = lambda x x\n", card=False, cat=cat)
add("syn_never_closed", "print('a', (1 + 2)\nx = 3\n", has=["never closed"], cat=cat)
add("syn_unmatched", "x = (1 + 2))\n", has=["unmatched ')'"], cat=cat)
add("syn_mismatched", "x = [1, 2)\n", has=["does not match"], cat=cat)
add("syn_unterminated_string", "print('hello)\n", has=["unterminated string literal"], cat=cat)
add("syn_unterminated_triple", "s = '''abc\nx = 1\n", has=["triple"], cat=cat)
add("syn_assign_in_if", "x = 1\nif x = 1:\n    pass\n", has=["`==`"], cat=cat)
add("syn_print_no_parens", "print 'hi'\n", has=["`print(...)`"], cat=cat)
add("syn_return_outside", "return 5\n", has=["inside a function"], cat=cat)
add("syn_break_outside", "break\n", has=["inside a `for` or `while` loop"], cat=cat)
add("syn_expected_indent", "def f():\nreturn 1\n", has=["indented"], cat=cat)
add("syn_unexpected_indent", "x = 1\n    y = 2\n", has=["unexpected indent"], cat=cat)
add("syn_unindent_mismatch", "if True:\n    x = 1\n  y = 2\n", has=["doesn't line up"], cat=cat)
add("syn_tabs_spaces", "if True:\n\tx = 1\n        y = 2\n", has=["Tabs and spaces"], cat=cat)
add("syn_curly_quotes", "print(\u201chello\u201d)\n", has=["curly"], cat=cat)
add("syn_missing_comma", "x = [1 2]\n", has=["comma"], cat=cat)
add("syn_invalid_decimal", "2nd = 5\n", card=False, cat=cat)
add("syn_keyword_as_name", "class = 5\n", card=False, cat=cat)
add("syn_else_alone", "else:\n    pass\n", card=False, cat=cat)
add("syn_in_user_module", "import broken\n", files={"broken.py": "if True\n    pass\n"}, has=["line 1", "colon"], cat=cat)
add("syn_double_equals_assign", "x = = 1\n", card=False, cat=cat)

# ----------------------------------------------------------------- chained / re-raised / handlers
cat = "chains"
add("chain_bare_reraise", "try:\n    x = 1 / 0\nexcept ZeroDivisionError:\n    print('logging')\n    raise\n",
    card=False, cat=cat)     # caught, then re-raised: "Python stops at the division" would be wrong
add("chain_raise_e", "try:\n    d = {}\n    d['k']\nexcept KeyError as e:\n    raise e\n", card=False, cat=cat)
add("chain_reraise_in_caller", "def f():\n    return 1 / 0\ntry:\n    f()\nexcept ZeroDivisionError:\n    raise\n",
    card=False, cat=cat)
add("chain_handled_then_other_error", "try:\n    1 / 0\nexcept ZeroDivisionError:\n    pass\nprint([][0])\n",
    has=["`[]`", "empty"], cat=cat)
# The comprehension's cleanup (PEP 709) restores `v` before the error leaves the
# frame, so its value at the error can't be read: no card rather than a guess.
add("chain_comprehension_cleanup", "print([10 // v for v in [2, 0]])\n", card=False, cat=cat)
add("chain_error_in_handler", "try:\n    int('x')\nexcept ValueError:\n    print(undefined_in_handler)\n", card=False, cat=cat)
add("chain_error_in_finally", "try:\n    pass\nfinally:\n    print([][0])\n", has=["empty"], cat=cat)
add("chain_generator", "def gen():\n    yield 1\n    yield [][1]\nprint(list(gen()))\n", has=["empty"], cat=cat)
add("chain_next_exhausted", "it = iter([])\nnext(it)\n", card=False, cat=cat)
add("chain_dict_changed", "d = {'a': 1}\nfor k in d:\n    d['b'] = 2\n", card=False, cat=cat)
add("chain_overflow", "import math\nprint(math.exp(1000))\n", card=False, cat=cat)
add("chain_exception_group", "raise ExceptionGroup('many', [ValueError('a')])\n", card=False, cat=cat)
add("chain_with_block", "class W:\n    def __enter__(self):\n        return self\n    def __exit__(self, *a):\n        return False\nwith W():\n    [][0]\n",
    has=["empty"], cat=cat)
add("chain_nested_function_in_comprehension", "def f(x):\n    return 10 // x\nprint([f(v) for v in [2, 0]])\n", has=["`x` is 0"], cat=cat)


# ----------------------------------------------------------------- the first 65 tricky cases (Tests/explain_cases.py)
# Their expectations, updated to the rules: no "did you mean" of our own,
# Python's own suggestion only; no card whenever a claim can't be verified.
import explain_cases as _old  # noqa: E402

_UPDATED = {
    "key_set_remove": dict(card=True, has=["set", "`s`", "5"], no=["dictionary"]),
    "key_dict_pop": dict(card=True, has=["`d`", "'b'", "pop"]),
    "name_typo": dict(card=False),            # Python's own "Did you mean" says it all
    "name_defined_later_toplevel": dict(card=True, has=["Line 2 creates `value`"], no=["False"]),
    "name_only_local_elsewhere": dict(card=True, has=["`secret` exists only inside the function `f`"]),
    "type_second_binop": dict(card=False),    # int * dict: nothing certain to add to the message
    "type_missing_arg_method": dict(card=False),
    "attr_list_push": dict(card=False),       # "'list' object has no attribute 'push'" says it all
    "attr_two_objects": dict(card=False),
    "type_compare_list_int": dict(card=False),
    # (this runner runs every program in its own folder, like the app)
    "file_cwd_not_script_folder": dict(card=True, has=["nothere.txt", "the folder the program is running in"],
                                       no=["os.chdir"]),
    "module_typo_of_package": dict(card=True, has=["`numpyy`"], no=["Install", "`import numpy`"]),
    "index_basic": dict(card=True, has=["`scores`", "3 items", "is 3"]),
    "type_len_none": dict(card=False),
    "value_unpack": dict(card=True, has=["2 names", "3 items"]),
    "zero_negative_power": dict(card=True, has=["negative power"], no=["A number was divided by zero"]),
}
for _name, _src, _inputs, _expect in _old.CASES:
    kw = _UPDATED.get(_name)
    if kw is None:
        kw = dict(card=False) if _expect is None else dict(card=True, has=_expect["has"], no=_expect["not"])
    add("first65_" + _name, _src, inputs=_inputs, cat="first-65", **kw)

# The right one of two operators is described (the first one works, the second fails).
add("type_second_binop_text", "a = 1\nb = 'x'\nc = (a + 1) + b\n", has=["`a + 1` (2)", "`b` ('x')"], cat="loose-match")
add("type_augassign_text_plus_number", "s = 'a'\ns += 5\n", has=["`s += str(5)`"], cat="loose-match")
add("type_augassign_number_plus_text", "total = 0\ntotal += 'five'\n", has=["`total` (0)", "'five'"],
    no=["str(total)", "f-string"], cat="loose-match")
