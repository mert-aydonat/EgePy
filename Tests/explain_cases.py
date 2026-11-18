"""Deliberately tricky error programs for the explanation rules.

Each case: (name, source, inputs, expect) where expect is
    None                      -> no card at all (only the traceback), or
    {"has": [...], "not": [...]}  -> the card's text must contain every
                                 "has" string and none of the "not" strings.
A wrong explanation is worse than none: whenever a rule cannot be sure,
the right answer is no card.
"""

CASES = [
    # -- IndexError ------------------------------------------------------------------
    ("index_basic", "scores = [90, 85, 70]\ni = 3\nprint(scores[i])\n", [],
     {"has": ["`scores`", "3 items", "index 3"], "not": []}),
    ("index_second_subscript", "a = [1, 2, 3]\nb = [4]\ni = 1\nprint(a[i] + b[i])\n", [],
     {"has": ["`b`", "1 item"], "not": ["`a` has"]}),
    ("index_manual_raise", "raise IndexError('custom problem')\n", [], None),
    ("index_from_library", "import random\nitems = []\nprint(random.choice(items))\n", [], None),
    ("index_pop_empty", "stack = []\nstack.pop()\n", [], {"has": ["`stack`", "empty"], "not": []}),
    ("index_pop_custom_message", "class S:\n    def pop(self):\n        raise IndexError('pop from empty list')\n"
     "s = S()\ns.pop()\n", [], None),
    ("index_string", "w = 'hey'\nprint(w[3])\n", [], {"has": ["`w`", "3 items"], "not": []}),
    ("index_multiline_expr", "a = [1, 2]\nb = [5]\nx = (a[1] +\n     b[2])\n", [],
     {"has": ["`b`"], "not": ["`a` has"]}),
    # -- KeyError --------------------------------------------------------------------
    ("key_basic", "ages = {'ali': 20}\nprint(ages['ece'])\n", [], {"has": ["`ages`", "'ece'"], "not": []}),
    ("key_set_remove", "s = {1, 2}\ns.remove(5)\n", [], None),
    ("key_dict_pop", "d = {'a': 1}\nd.pop('b')\n", [], None),
    ("key_manual_raise", "raise KeyError('token')\n", [], None),
    ("key_second_dict", "d1 = {'a': 1}\nd2 = {'b': 2}\nprint(d1['a'] + d2['a'])\n", [],
     {"has": ["`d2`"], "not": ["`d1` has"]}),
    ("key_in_library", "import os\nprint(os.environ['EGEPY_SURELY_NOT_SET_42'])\n", [], None),
    # -- NameError / UnboundLocalError --------------------------------------------------
    ("name_typo", "total = 1\nprint(totl)\n", [], {"has": ["`totl`", "`total`"], "not": []}),
    ("name_defined_later_toplevel", "print(value)\nvalue = 3\n", [], {"has": ["line 2"], "not": []}),
    ("name_only_local_elsewhere", "def f():\n    secret = 1\n    return secret\nprint(secret)\n", [],
     {"has": ["`secret`"], "not": ["created later", "line 2"]}),
    ("name_manual_raise", "raise NameError('something odd')\n", [], None),
    ("unbound_basic", "count = 0\ndef bump():\n    count += 1\nbump()\n", [],
     {"has": ["`count`", "global count"], "not": []}),
    ("unbound_after_del", "def f():\n    x = 1\n    del x\n    return x\nf()\n", [],
     {"has": ["`x`"], "not": ["at the start of the function"]}),
    ("free_variable", "def outer():\n    def inner():\n        return y\n    r = inner()\n    y = 1\n    return r\n"
     "outer()\n", [], {"has": ["`y`"], "not": ["created later in the file"]}),
    # -- TypeError -----------------------------------------------------------------------
    ("type_str_plus_int", "age = 20\nprint('I am ' + age)\n", [], {"has": ["`age`", "str(age)"], "not": []}),
    ("type_second_binop", "a = 1\nb = 'x'\nc = (a + 1) * {}\n", [], None),      # `{}` can't be evaluated safely: not sure -> no card
    ("type_mult_mismatch", "x = [1]\ny = 2.5\nprint(x * y)\n", [], {"has": ["`x * y`", "`y`", "2.5"], "not": []}),
    ("type_augassign", "total = 0\ntotal += 'five'\n", [], {"has": ["`total`", "'five'"], "not": []}),
    ("type_wrong_arg_count_function", "def area(w, h):\n    return w * h\narea(1, 2, 3)\n", [],
     {"has": ["area"], "not": ["self", "method"]}),
    ("type_missing_arg_method", "class C:\n    def go(self, n):\n        return n\nC.go(5)\n", [],
     {"has": ["go"], "not": []}),
    ("type_compare_list_int", "print([1] < 3)\n", [], {"has": ["list", "int"], "not": ["text", "input()"]}),
    ("type_compare_str_int", "x = input()\nprint(x > 3)\n", ["7"], {"has": ["str", "int"], "not": []}),
    ("type_len_none", "x = None\nprint(len(x))\n", [], {"has": ["None"], "not": ["digits"]}),
    ("type_len_int", "n = 1234\nprint(len(n))\n", [], {"has": ["len(str("], "not": []}),
    ("type_not_subscriptable_second", "a = [1]\nb = 5\nprint(a[0] + b[0])\n", [],
     {"has": ["`b`"], "not": ["`a`"]}),
    ("type_not_callable_second", "f = print\nn = 3\nf(n(2))\n", [], {"has": ["`n`"], "not": ["`f`"]}),
    ("type_manual_raise", "raise TypeError('bad things')\n", [], None),
    # -- ValueError ----------------------------------------------------------------------
    ("value_int_parse", "n = int('twelve')\n", [], {"has": ["'twelve'"], "not": []}),
    ("value_remove_missing", "items = [1, 2]\nitems.remove(4)\n", [], {"has": ["4", "`items`"], "not": []}),
    ("value_math_domain_two_calls", "import math\nx = -4\nprint(math.sqrt(abs(x)) + math.log(x))\n", [],
     {"has": ["`math.log()`", "-4"], "not": ["`math.sqrt()` got"]}),
    ("value_math_domain_single", "import math\nx = -4\nprint(math.sqrt(x))\n", [], {"has": ["-4"], "not": []}),
    ("value_manual_raise", "raise ValueError('insufficient funds')\n", [], None),
    ("value_unpack", "a, b = [1, 2, 3]\n", [], {"has": ["2 values"], "not": []}),
    # -- AttributeError ------------------------------------------------------------------
    ("attr_list_push", "names = []\nnames.push(1)\n", [], {"has": ["`names`", "append"], "not": []}),
    ("attr_none_result", "x = [3, 1].sort()\nx.append(2)\n", [], {"has": ["None"], "not": []}),
    ("attr_two_objects", "a = 'x'\nb = 5\nprint(a.upper(), b.upper())\n", [], {"has": ["`b`"], "not": ["`a`"]}),
    ("attr_manual_raise", "raise AttributeError('no such thing')\n", [], None),
    # -- ZeroDivisionError ---------------------------------------------------------------
    ("zero_basic", "values = []\nprint(sum(values) / len(values))\n", [], {"has": ["`values` is empty"], "not": []}),
    ("zero_second_division", "a, b = 4, 0\nprint(a / 2 + a / b)\n", [], {"has": ["`b`"], "not": ["`2`, which is 0"]}),
    ("zero_negative_power", "print(0.0 ** -1)\n", [], {"has": ["negative power"], "not": ["A number was divided by zero"]}),
    ("zero_divmod", "print(divmod(5, 0))\n", [], {"has": ["divmod"], "not": []}),
    ("zero_manual_raise", "raise ZeroDivisionError('custom')\n", [], None),
    # -- RecursionError ------------------------------------------------------------------
    ("recursion_self", "def f(n):\n    return f(n + 1)\nf(0)\n", [], {"has": ["`f`", "itself"], "not": []}),
    ("recursion_mutual", "def even(n):\n    return odd(n - 1)\ndef odd(n):\n    return even(n - 1)\neven(5)\n", [],
     {"has": ["`even`", "`odd`"], "not": ["calling itself"]}),
    ("recursion_manual_raise", "raise RecursionError('pretend')\n", [], None),
    # -- FileNotFoundError ---------------------------------------------------------------
    ("file_missing", "open('nothere.txt')\n", [], {"has": ["nothere.txt"], "not": []}),
    ("file_after_chdir", "import os, tempfile\nos.chdir(tempfile.gettempdir())\nopen('nothere_xyz.txt')\n", [],
     {"has": ["nothere_xyz.txt"], "not": ["next to your .py file"]}),
    ("file_cwd_not_script_folder", "open('nothere.txt')\n", [], {"has": ["nothere.txt", "running in now"],
     "not": ["changed its folder", "os.chdir", "next to your .py file"]}),
    ("file_missing_folder", "import os\nos.listdir('no_such_folder')\n", [], {"has": ["no_such_folder"], "not": []}),
    # -- ModuleNotFoundError -------------------------------------------------------------
    ("module_typo_of_package", "import numpyy\n", [], {"has": ["numpyy", "`import numpy`"], "not": ["Install numpyy"]}),
    ("module_known_package", "import requests\n", [], {"has": ["requests"], "not": []}),
    ("module_stdlib_typo", "import mathh\n", [], {"has": ["math"], "not": ["Install"]}),
    ("module_random_name", "import zzqqxxv\n", [], {"has": ["zzqqxxv"], "not": ["Install"]}),
    ("module_manual_raise", "raise ModuleNotFoundError('pretend')\n", [], None),
    # -- Syntax ----------------------------------------------------------------------------
    ("syntax_colon", "if True\n    pass\n", [], {"has": ["colon"], "not": []}),
    ("syntax_indent", "def f():\nreturn 1\n", [], {"has": ["indent"], "not": []}),
    # -- no rule ---------------------------------------------------------------------------
    ("other_assertion", "assert 1 == 2, 'math broke'\n", [], None),
    ("other_custom_exception", "class Oops(Exception):\n    pass\nraise Oops('x')\n", [], None),
    ("other_overflow", "import math\nprint(math.exp(1000))\n", [], None),
]
