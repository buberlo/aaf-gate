# Add a versioned industry template

Use synthetic data. Each directory represents one versioned example. To
create a new one, start with an existing template that has a similar shape.

1. Create a directory such as `templates/demo-intake/` and include both
   `README.md` and `template.json`. Describe the intended inputs, required
   configuration and limitations in the README.
2. Set a unique `template_id` and a `template_version` in the JSON. Review
   the complete body, including defaults and permitted fields. When revising
   a registered template, bump its version instead of reusing an existing key.
3. Compute the hash of the validated object. A checksum of the raw file
   includes formatting and will not match the core's canonical hash.

From `core/`, run the following with your new directory name. The example
uses a checked-in template so you can verify the command first.

```sh
python3 - <<'PY'
import json
from pathlib import Path
from framework.canon import hash_value
from framework.configplane import validate_template
from framework.templates import template_key

path = Path("../templates/auto-service-appointment-intake/template.json")
body = validate_template(json.loads(path.read_text(encoding="utf-8")))
key = template_key(body["template_id"], body["template_version"])
print(json.dumps({key: hash_value(body)}, indent=2))
PY
```

Add the printed key and value to the existing object in
`templates/HASHES.json`. Keep one entry per checked-in template. Review
the JSON, documentation and registry diff together. An unregistered version
must still fail with `TEMPLATE_UNLISTED`, and a changed body under the
same key must still fail with `TEMPLATE_HASH_MISMATCH`. Investigate a
mismatch before changing a registry entry.

From `core/`, verify both the registry and the complete suite.

```sh
python3 -m unittest discover -s tests -p 'test_template_hashes.py' -v
python3 -m unittest discover -s tests -p 'test_template_registry.py' -v
python3 -m unittest discover -s tests -q
```
