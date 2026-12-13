#!/usr/bin/env python3
"""Lists the texts the sources look up: the keys of L("…") and the nouns of counted(n, "one", "many")."""
import glob, json, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
LITERAL = r'"((?:[^"\\]|\\.)*)"'


SERVICES = {
    'playWithTuneMender': 'Play with TuneMender',
    'addToTuneMenderQueue': "Add to TuneMender's Queue",
}
FOLDER = 'Folder of music'
DOCUMENTS = {
    'tmviz': ('visualization', 'TuneMender Visualization', 'public.plain-text'),
    'tmskin': ('booth-skin', 'TuneMender Booth Skin', 'public.json'),
}
SYSTEM = {
    'ServicesMenu.strings': list(SERVICES.values()),
    'InfoPlist.strings': [FOLDER] + [item[1] for item in DOCUMENTS.values()],
}


def unescape(text):
    return text.replace('\\n', '\n').replace('\\"', '"').replace('\\\\', '\\')


def scan():
    keys, plurals = set(), {}
    for path in sorted(glob.glob(os.path.join(ROOT, 'Sources', '*', '*.swift'))):
        source = open(path, encoding='utf-8').read()
        for match in re.finditer(r'\bL\(' + LITERAL, source):
            keys.add(unescape(match.group(1)))
        for match in re.finditer(r'\bcounted\((?:[^()"]|\((?:[^()"]|\([^()]*\))*\))*,\s*' + LITERAL + r',\s*' + LITERAL + r'\)', source):
            plurals['%lld ' + unescape(match.group(2))] = '%lld ' + unescape(match.group(1))
    for group in SYSTEM.values():
        keys.update(group)
    return keys, plurals


if __name__ == '__main__':
    keys, plurals = scan()
    json.dump({'keys': sorted(keys), 'plurals': dict(sorted(plurals.items()))}, sys.stdout, ensure_ascii=False, indent=1)
