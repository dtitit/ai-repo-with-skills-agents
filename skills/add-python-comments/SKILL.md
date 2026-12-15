---
name: add-python-comments
description: Adds comments and docstrings to Python code following PEP 8 and PEP 257 conventions.
---

# Add Python Comments

This skill helps you add comments and docstrings to Python code following PEP 8 (style guide) and PEP 257 (docstring conventions).

## When to Use This Skill

Use this skill when you need to:

- Add inline comments to explain complex logic
- Add module, class, and function docstrings
- Document function parameters, return values, and exceptions
- Explain the "why" behind code decisions (not just the "what")
- Update existing comments after refactoring

## Commenting Conventions

### Inline Comments (PEP 8)

- Use inline comments sparingly; they should explain the **why**, not the **what**.
- Place comments on their own line, indented to the same level as the code.
- Separate the comment from code by at least two spaces.
- Start comments with a capital letter.

```python
# Good: explains intent
timeout = 30  # seconds; allows slow networks to complete

# Bad: restates the code
x = x + 1  # increment x by 1
```

### Block Comments

Use block comments to explain a section of code. Indent them to the same level as the following code.

```python
# Before processing the data, validate that all required
# fields are present and types are correct. This prevents
# cascading failures downstream in the pipeline.
for record in records:
    validate(record)
```

### Docstrings (PEP 257)

Use docstrings for all public modules, classes, functions, and methods.

**One-liner docstring:**

```python
def add(a, b):
    """Return the sum of a and b."""
    return a + b
```

**Multi-line docstring (numpydoc / Google style):**

```python
def process_data(data, normalize=False):
    """Process a list of records and return cleaned results.

    Parameters
    ----------
    data : list[dict]
        Raw records to process. Each record must contain an "id" key.
    normalize : bool, optional
        If True, scale values to the [0, 1] range. Default is False.

    Returns
    -------
    list[dict]
        Cleaned records with an additional "normalized" field.

    Raises
    ------
    ValueError
        If any record is missing the required "id" key.
    """
    ...
```

### Class Docstrings

```python
class DataProcessor:
    """Processes and validates incoming data records.

    Attributes
    ----------
    threshold : float
        Minimum confidence score required to accept a record.
    """

    def __init__(self, threshold: float = 0.5):
        """Initialize the processor with a confidence threshold."""
        self.threshold = threshold
```

## What to Comment

Do comment:

- Complex algorithms and non-obvious logic
- The reason for a workaround or magic number
- Public API contracts (parameters, returns, exceptions)
- Edge cases and assumptions
- Why a particular approach was chosen over alternatives

Do NOT comment:

- Self-evident code (e.g., `i += 1  # increment i`)
- Code that is already clear from variable/function names
- Commented-out code (delete it; use version control instead)

## Workflow

1. Read the function/module and identify what is not self-evident.
2. Add a docstring describing purpose, parameters, returns, and exceptions.
3. Add inline comments only where the "why" is unclear.
4. Run `python -m py_compile` or a linter to confirm the code still parses.
5. Keep comments up to date when the code changes.
