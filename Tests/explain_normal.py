"""Common beginner errors, written the way students write them.
The card must be right and mention the real values. Run with Tests/explain_suite.py.
"""
from explain_suite import C

CASES = []


def add(*a, **k):
    CASES.append(C(*a, **k))


# -- undefined names -------------------------------------------------------------
cat = "name"
add("n_name_typo_variable", "score = 90\nprint(scroe)\n", card=False, cat=cat)
add("n_name_case", "Name = 'Ada'\nprint(name)\n", card=False, cat=cat)
add("n_name_used_before", "print(total)\ntotal = 0\n", has=["`total`", "Line 2 creates"], cat=cat)
add("n_name_text_without_quotes", "print(hello)\n", card=False, cat=cat)
add("n_name_forgot_import_random", "x = random.randint(1, 6)\n", card=False, cat=cat)
add("n_name_forgot_import_math", "print(math.pi)\n", card=False, cat=cat)
add("n_name_print_typo", "Print('hi')\n", card=False, cat=cat)
add("n_name_input_typo", "name = inpt('Name: ')\n", card=False, cat=cat)
add("n_name_function_not_defined_yet", "greet()\ndef greet():\n    print('hi')\n", has=["`greet`", "Line 2 creates"], cat=cat)
add("n_name_loop_variable_typo", "for i in range(3):\n    print(j)\n", card=False, cat=cat)
add("n_name_local_used_outside", "def f():\n    result = 5\nf()\nprint(result)\n", has=["`result`"], cat=cat)
add("n_name_true_lowercase", "done = true\n", card=False, cat=cat)

# -- unbound locals --------------------------------------------------------------------
cat = "unbound"
add("n_unbound_counter", "count = 0\ndef add():\n    count = count + 1\nadd()\n", has=["`count`", "global count"], cat=cat)
add("n_unbound_plus_equals", "total = 0\ndef add(x):\n    total += x\nadd(5)\n", has=["`total`", "`total += x`", "global total"], cat=cat)
add("n_unbound_score", "score = 10\ndef bonus():\n    score += 5\n    return score\nbonus()\n", has=["`score`", "`bonus`"], cat=cat)

# -- indentation / syntax ------------------------------------------------------------------
cat = "syntax"
add("n_syn_missing_colon_if", "age = 15\nif age > 18\n    print('adult')\n", has=["line 2", "colon"], cat=cat)
add("n_syn_missing_colon_for", "for i in range(3)\n    print(i)\n", has=["line 1", "colon"], cat=cat)
add("n_syn_missing_colon_while", "n = 3\nwhile n > 0\n    n -= 1\n", has=["line 2", "colon"], cat=cat)
add("n_syn_missing_colon_else", "x = 1\nif x:\n    pass\nelse\n    pass\n", has=["line 4", "colon"], cat=cat)
add("n_syn_missing_colon_def", "def area(r)\n    return 3.14 * r * r\n", has=["line 1", "colon"], cat=cat)
add("n_syn_not_indented", "if True:\nprint('yes')\n", has=["indented"], cat=cat)
add("n_syn_not_indented_def", "def hello():\nprint('hi')\n", has=["indented"], cat=cat)
add("n_syn_extra_indent", "x = 1\n  print(x)\n", has=["unexpected indent"], cat=cat)
add("n_syn_unclosed_paren", "print('total:', (3 + 4)\n", has=["never closed"], cat=cat)
add("n_syn_unclosed_bracket", "nums = [1, 2, 3\nprint(nums)\n", has=["never closed"], cat=cat)
add("n_syn_unterminated", "print(\"hello)\n", has=["unterminated"], cat=cat)
add("n_syn_equals_in_if", "x = 3\nif x = 3:\n    print('three')\n", has=["`==`"], cat=cat)
add("n_syn_print_python2", "print 'hello'\n", has=["`print(...)`"], cat=cat)
add("n_syn_extra_paren", "print((1 + 2)))\n", has=["unmatched ')'"], cat=cat)
add("n_syn_mixed_brackets", "print([1, 2)\n", has=["does not match"], cat=cat)
add("n_syn_return_outside", "x = 5\nreturn x\n", has=["inside a function"], cat=cat)
add("n_syn_unindent", "for i in range(2):\n    print(i)\n  print('done')\n", has=["doesn't line up"], cat=cat)

# -- int(input()) and conversions ------------------------------------------------------------
cat = "input"
add("n_int_input_word", "age = int(input('Age: '))\n", inputs=["twenty"], has=["'twenty'"], cat=cat)
add("n_int_input_decimal", "n = int(input('Number: '))\n", inputs=["3.5"], has=["'3.5'", "float('3.5')"], cat=cat)
add("n_int_input_empty", "n = int(input('Number: '))\n", inputs=[""], has=["''", "empty"], cat=cat)
add("n_int_input_with_unit", "w = int(input('Weight: '))\n", inputs=["70kg"], has=["'70kg'"], cat=cat)
add("n_float_input_comma", "x = float(input('Price: '))\n", inputs=["4,99"], has=["'4,99'", "'4.99'"], cat=cat)
add("n_float_input_word", "x = float(input('Price: '))\n", inputs=["cheap"], has=["'cheap'"], cat=cat)
add("n_int_text_variable", "s = 'ten'\nprint(int(s) + 1)\n", has=["'ten'"], cat=cat)
add("n_input_plus_number", "age = input('Age: ')\nprint(age + 1)\n", inputs=["17"], has=["`age` ('17')", "int(age)"], cat=cat)
add("n_input_compare_number", "age = input('Age: ')\nif age > 18:\n    print('adult')\n", inputs=["20"],
    has=["`age`", "a string (str)", "int(age)"], cat=cat)
add("n_input_times_float", "n = input('n: ')\nprint(n * 1.5)\n", inputs=["4"], has=["`n` ('4')", "1.5"], cat=cat)

# -- lists ---------------------------------------------------------------------------------------
cat = "list"
add("n_list_off_by_one_loop", "nums = [4, 8, 15]\nfor i in range(len(nums) + 1):\n    print(nums[i])\n",
    has=["`nums`", "3 items", "0 to 2", "`i` is 3"], cat=cat)
add("n_list_index_length", "names = ['a', 'b']\nprint(names[len(names)])\n", has=["`names`", "2 items", "length of `names`"], cat=cat)
add("n_list_index_one_based", "colors = ['red', 'green', 'blue']\nprint(colors[3])\n", has=["`colors`", "3 items", "0 to 2"], cat=cat)
add("n_list_empty_first", "results = []\nprint(results[0])\n", has=["`results`", "empty"], cat=cat)
add("n_list_while_loop", "a = [1, 2, 3]\ni = 0\nwhile i <= len(a):\n    print(a[i])\n    i += 1\n",
    has=["`a`", "3 items", "`i` is 3"], cat=cat)
add("n_list_assign_new_index", "a = []\na[0] = 5\n", has=["`a`", "empty", "append"], cat=cat)
add("n_list_negative_too_far", "a = [1, 2]\nprint(a[-3])\n", has=["`a`", "-2 to -1"], cat=cat)
add("n_list_pop_empty", "queue = []\nqueue.pop()\n", has=["`queue`", "empty list"], cat=cat)
add("n_list_remove_missing", "fruits = ['apple', 'pear']\nfruits.remove('banana')\n", has=["'banana'", "`fruits`", "['apple', 'pear']"], cat=cat)
add("n_list_index_missing", "nums = [3, 5]\nprint(nums.index(4))\n", has=["4", "`nums`"], cat=cat)
add("n_list_index_with_str", "nums = [3, 5]\ni = input('Which? ')\nprint(nums[i])\n", inputs=["1"], has=["`i` ('1')", "int(i)"], cat=cat)
add("n_list_index_float", "nums = [3, 5, 7]\nmid = len(nums) / 2\nprint(nums[mid])\n", has=["1.5", "a decimal number (float)"], cat=cat)
add("n_list_append_typo", "a = []\na.apend(3)\n", card=False, cat=cat)
add("n_list_push", "stack = []\nstack.push(1)\n", card=False, cat=cat)
add("n_list_plus_number", "nums = [1, 2]\nnums = nums + 3\n", card=False, cat=cat)
add("n_list_sort_returns_none", "nums = [3, 1, 2]\nnums = nums.sort()\nprint(nums[0])\n", has=["`nums` is None"], cat=cat)
add("n_list_compare_with_number", "nums = [1, 2]\nif nums > 1:\n    pass\n", card=False, cat=cat)

# -- strings -----------------------------------------------------------------------------------------
cat = "string"
add("n_str_plus_int_print", "age = 16\nprint('You are ' + age + ' years old')\n", has=["`age` (16)", "str(age)"], cat=cat)
add("n_str_plus_float", "price = 9.99\nprint('Price: ' + price)\n", has=["`price` (9.99)", "str(price)"], cat=cat)
add("n_int_plus_str", "n = 3\nprint(n + ' apples')\n", has=["`n` (3)"], cat=cat)
add("n_str_index_out", "word = 'cat'\nprint(word[3])\n", has=["string", "`word`", "3 items", "0 to 2"], cat=cat)
add("n_str_change_letter", "word = 'cat'\nword[0] = 'b'\n", has=["`word` ('cat')", "immutable"], cat=cat)
add("n_str_upper_typo", "s = 'hi'\nprint(s.uper())\n", card=False, cat=cat)
add("n_str_lenght", "s = 'hello'\nprint(s.lenght())\n", card=False, cat=cat)
add("n_str_minus", "s = 'hello'\nprint(s - 'o')\n", card=False, cat=cat)
add("n_str_index_by_letter", "s = 'hello'\nprint(s['h'])\n", card=False, cat=cat)
add("n_str_call", "name = 'Ada'\nprint(name())\n", has=["`name` ('Ada')", "not a function"], cat=cat)
add("n_str_shadow_str", "str = 'text'\nprint(str(5))\n", has=["hides Python's built-in"], cat=cat)
add("n_str_len_number", "n = 2024\nprint(len(n))\n", has=["`n` (2024)", "len(str(n))"], cat=cat)

# -- dictionaries ---------------------------------------------------------------------------------------
cat = "dict"
add("n_dict_missing_key", "grades = {'ali': 90, 'ece': 85}\nprint(grades['can'])\n", has=["`grades`", "'can'", "'ali', 'ece'"], cat=cat)
add("n_dict_key_case", "ages = {'Ali': 20}\nprint(ages['ali'])\n", has=["'ali'", "'Ali'"], cat=cat)
add("n_dict_key_from_input", "phone = {'ali': '123'}\nname = input('Name: ')\nprint(phone[name])\n", inputs=["veli"],
    has=["`phone`", "'veli'", "'ali'"], cat=cat)
add("n_dict_number_key_as_text", "d = {1: 'one'}\nk = input('Key: ')\nprint(d[k])\n", inputs=["1"], has=["'1'", "Its keys are: 1"], cat=cat)
add("n_dict_count_without_init", "counts = {}\nfor w in ['a', 'b']:\n    counts[w] += 1\n", has=["`counts`", "'a'", "empty"], cat=cat)
add("n_dict_empty", "d = {}\nprint(d['x'])\n", has=["empty"], cat=cat)
add("n_dict_dot_access", "p = {'name': 'Ada'}\nprint(p.name)\n", has=["`p` is a dictionary", "`p['name']`"], cat=cat)
add("n_dict_del_missing", "d = {'a': 1}\ndel d['z']\n", has=["'z'"], cat=cat)

# -- division ---------------------------------------------------------------------------------------------
cat = "zero"
add("n_zero_average_empty", "marks = []\nprint(sum(marks) / len(marks))\n", has=["`len(marks)` is 0", "`marks` is empty"], cat=cat)
add("n_zero_variable", "total, count = 10, 0\nprint(total / count)\n", has=["`count` is 0"], cat=cat)
add("n_zero_input", "a = int(input('a: '))\nb = int(input('b: '))\nprint(a / b)\n", inputs=["5", "0"], has=["`b` is 0"], cat=cat)
add("n_zero_modulo_check", "n = 0\nif 10 % n == 0:\n    pass\n", has=["`n` is 0"], cat=cat)
add("n_zero_integer_division", "pages, per = 7, 0\nprint(pages // per)\n", has=["`per` is 0"], cat=cat)
add("n_zero_in_function", "def ratio(a, b):\n    return a / b\nratio(1, 0)\n", has=["`b` is 0"], cat=cat)

# -- functions -----------------------------------------------------------------------------------------------
cat = "function"
add("n_fn_missing_argument", "def greet(name):\n    print('Hi', name)\ngreet()\n", has=["def greet(name)", "missing 1 required positional argument: 'name'"], cat=cat)
add("n_fn_too_many_arguments", "def square(x):\n    return x * x\nsquare(2, 3)\n", has=["def square(x)", "takes 1 positional argument but 2 were given"], cat=cat)
add("n_fn_two_missing", "def add(a, b):\n    return a + b\nadd()\n", has=["missing 2 required positional arguments"], cat=cat)
add("n_fn_wrong_keyword", "def pay(amount):\n    return amount\npay(money=5)\n", has=["unexpected keyword argument 'money'"], cat=cat)
add("n_fn_forgot_return_plus", "def double(x):\n    x * 2\nresult = double(4)\nprint(result + 1)\n", has=["`result` (None)", "None"], cat=cat)
add("n_fn_forgot_return_index", "def get_list():\n    items = [1, 2]\nfirst = get_list()\nprint(first[0])\n", has=["`first` is None"], cat=cat)
add("n_fn_forgot_return_len", "def names():\n    n = ['a']\nx = names()\nprint(len(x))\n", card=False, cat=cat)
add("n_fn_forgot_return_method", "def make():\n    d = []\nlst = make()\nlst.append(1)\n", has=["`lst` is None", "`append`"], cat=cat)
add("n_fn_call_number_variable", "total = 5\ntotal(3)\n", has=["`total` (5)", "not a function"], cat=cat)
add("n_fn_shadow_sum", "sum = 0\nprint(sum([1, 2]))\n", has=["hides Python's built-in"], cat=cat)
add("n_fn_recursion_no_base", "def countdown(n):\n    print(n)\n    countdown(n - 1)\ncountdown(3)\n", has=["`countdown`", "called itself", "1000"], cat=cat)
add("n_fn_recursion_wrong_base", "def fact(n):\n    if n == 0:\n        return 1\n    return n * fact(n - 2)\nfact(5)\n",
    has=["`fact`", "called itself"], cat=cat)

# -- loops / iteration / unpacking ------------------------------------------------------------------------------
cat = "loop"
add("n_loop_over_number", "n = 5\nfor i in n:\n    print(i)\n", has=["`n` (5)", "range(n)"], cat=cat)
add("n_loop_over_len", "a = [1, 2]\nfor i in len(a):\n    print(i)\n", card=None, has=["range("], cat=cat)
add("n_unpack_too_many", "a, b = 1, 2, 3\n", has=["2 names", "3 items"], cat=cat)
add("n_unpack_not_enough", "x, y, z = [1, 2]\n", has=["3 names", "2 items"], cat=cat)
add("n_unpack_split", "first, last = 'Ada King Lovelace'.split()\n", card=None, has=["2 names", "3 items"], cat=cat)
add("n_unpack_pairs", "for name, age in [('ali', 20), ('ece',)]:\n    pass\n", has=["2 names", "current item of the loop has 1 value"], cat=cat)
add("n_tuple_change", "point = (1, 2)\npoint[0] = 5\n", has=["`point` ((1, 2))"], cat=cat)

# -- files / modules / math --------------------------------------------------------------------------------------
cat = "other"
add("n_file_missing", "f = open('data.txt')\n", has=["'data.txt'", "folder of your .py file"], cat=cat)
add("n_file_wrong_extension", "open('notes.text')\n", files={"notes.txt": "x\n"}, has=["'notes.text'", "'notes.txt'"], cat=cat)
add("n_file_in_folder", "open('data/list.csv')\n", has=["'data'", "does not exist"], cat=cat)
add("n_module_numpy_typo", "import nump\n", has=["`nump`"], no=["Install"], cat=cat)
add("n_module_pygame", "import pygame\n", has=["`pygame`", "Install pygame"], cat=cat)
add("n_module_own_file_typo", "import helpr\n", files={"helper.py": "x = 1\n"}, has=["`helpr`"], no=["Install", "helper`?"], cat=cat)
add("n_math_sqrt_negative", "import math\nprint(math.sqrt(-9))\n", has=["`math.sqrt()`", "-9"], cat=cat)
add("n_math_log_zero", "import math\nx = 0\nprint(math.log(x))\n", has=["`math.log()`", "0"], cat=cat)
add("n_attr_on_int", "age = 20\nage.append(1)\n", card=False, cat=cat)
add("n_attr_none", "x = None\nprint(x.upper())\n", has=["`x` is None"], cat=cat)
