"""Makes a library older, as if its captures were taken long ago: old.py <folder> <days>"""
import json, os, sys
root, shift = sys.argv[1], int(sys.argv[2]) * 86400

def older(value):
    if isinstance(value, dict):
        return {key: item - shift if key in ("createdAt", "updatedAt") and isinstance(item, (int, float)) else older(item)
                for key, item in value.items()}
    return [older(item) for item in value] if isinstance(value, list) else value

for folder, _, names in os.walk(root):
    for name in names:
        path = os.path.join(folder, name)
        time = os.path.getmtime(path) - shift
        if name in ("history.json", "editorHistory.json"):
            with open(path) as file: data = json.load(file)
            with open(path, "w") as file: json.dump(older(data), file)
        os.utime(path, (time, time))
