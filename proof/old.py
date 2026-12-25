"""Makes a library older, as if its captures were taken long ago: old.py <folder> <days>"""
import datetime, json, os, sys
root, days = sys.argv[1], int(sys.argv[2])
DATES, TEXT = ("createdAt", "updatedAt", "lastOpenedAt"), "%Y-%m-%dT%H:%M:%SZ"

def earlier(date):
    if isinstance(date, (int, float)): return date - days * 86400
    return (datetime.datetime.strptime(date, TEXT) - datetime.timedelta(days=days)).strftime(TEXT) if date else date

def older(value):
    if isinstance(value, dict): return {key: earlier(item) if key in DATES else older(item) for key, item in value.items()}
    return [older(item) for item in value] if isinstance(value, list) else value

# From the inside out, because a change to a file is a change to its folder.
for folder, _, names in os.walk(root, topdown=False):
    for path in [os.path.join(folder, name) for name in names] + [folder]:
        time = os.path.getmtime(path) - days * 86400
        if path.endswith(".json"):
            with open(path) as file: data = json.load(file)
            with open(path, "w") as file: json.dump(older(data), file)
        os.utime(path, (time, time))
