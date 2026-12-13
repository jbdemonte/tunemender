#!/usr/bin/env python3
"""Turns the catalogues of this folder (<language>.json) into what macOS reads.

  build.py <folder>   writes <folder>/<language>.lproj/Localizable.strings and Plurals.stringsdict
  build.py --check    verifies every catalogue against the texts the sources look up

A catalogue is {"strings": {English text: translation}, "plurals": {"%lld tracks": {"one": …, "other": …}}}.
English needs no strings: the keys are the English texts.
"""
import glob, json, os, plistlib, re, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import keys as sources

HERE = os.path.dirname(os.path.abspath(__file__))
# The plural forms each language needs (Unicode CLDR, integers only).
FORMS = {
    'one other': 'en fr es pt-PT pt-BR de it nl tr hu sv da nb fi el',
    'one few many other': 'pl cs ru uk',
    'one few other': 'ro',
    'other': 'id ja ko zh-Hans zh-Hant th vi',
}
CATEGORIES = {language: forms.split() for forms, languages in FORMS.items() for language in languages.split()}


def catalogues():
    return {os.path.basename(path)[:-5]: json.load(open(path, encoding='utf-8')) for path in sorted(glob.glob(os.path.join(HERE, '*.json')))}


def placeholders(text):
    """What a translation must keep: its %@ and %lld, whatever their order."""
    found = re.findall(r'%(?:(\d+)\$)?(@|lld)', text)
    if any(position for position, _ in found):
        return sorted(position + kind for position, kind in found)
    return sorted(str(index + 1) + kind for index, (_, kind) in enumerate(found))


def check():
    wanted, plurals = sources.scan()
    problems = []
    found = catalogues()
    for language in CATEGORIES:
        if language not in found:
            problems.append(f'{language}: no catalogue')
    for language, catalogue in found.items():
        if language not in CATEGORIES:
            problems.append(f'{language}: plural forms unknown, add the language to FORMS'); continue
        strings, forms = catalogue.get('strings', {}), catalogue.get('plurals', {})
        for group in sources.SYSTEM.values():
            for key in group:
                if not strings.get(key, '').strip():
                    problems.append(f'{language}: missing system title "{key}"')
        if language != 'en':
            for key in sorted(wanted - set(strings)):
                problems.append(f'{language}: missing "{key}"')
            for key in sorted(set(strings) - wanted):
                problems.append(f'{language}: not used "{key}"')
            for key in sorted(wanted & set(strings)):
                value = strings[key]
                if not value.strip() and key.strip():
                    problems.append(f'{language}: empty "{key}"')
                if '\\' in value and '\\' not in key:
                    problems.append(f'{language}: a backslash is written out in "{key}" → "{value}"')
                if placeholders(key) != placeholders(value):
                    problems.append(f'{language}: placeholders differ in "{key}" → "{value}"')
        for key in sorted(set(plurals) - set(forms)):
            problems.append(f'{language}: missing plural "{key}"')
        for key in sorted(set(forms) - set(plurals)):
            problems.append(f'{language}: plural not used "{key}"')
        for key in sorted(set(plurals) & set(forms)):
            if sorted(forms[key]) != sorted(CATEGORIES[language]):
                problems.append(f'{language}: plural "{key}" has {sorted(forms[key])}, wants {sorted(CATEGORIES[language])}')
            for category, value in forms[key].items():
                if value.count('%lld') > 1 or '%@' in value or not value.strip():
                    problems.append(f'{language}: plural "{key}" / {category} is wrong: "{value}"')
    return problems


def quoted(text):
    return '"' + text.replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n') + '"'


def build(folder):
    wanted, _ = sources.scan()
    for language, catalogue in catalogues().items():
        target = os.path.join(folder, language + '.lproj')
        os.makedirs(target, exist_ok=True)
        strings = catalogue.get('strings', {})
        with open(os.path.join(target, 'Localizable.strings'), 'w', encoding='utf-8') as out:
            for key in sorted(wanted):
                out.write(f'{quoted(key)} = {quoted(strings.get(key, key))};\n')
        for name, group in sources.SYSTEM.items():
            with open(os.path.join(target, name), 'w', encoding='utf-8') as out:
                for key in group:
                    out.write(f'{quoted(key)} = {quoted(strings[key])};\n')
        rules = {}
        for key, forms in catalogue.get('plurals', {}).items():
            rules[key] = {'NSStringLocalizedFormatKey': '%#@count@',
                          'count': dict(forms, NSStringFormatSpecTypeKey='NSStringPluralRuleType', NSStringFormatValueTypeKey='lld')}
        with open(os.path.join(target, 'Plurals.stringsdict'), 'wb') as out:
            plistlib.dump(rules, out)


if __name__ == '__main__':
    if sys.argv[1:] == ['--check']:
        problems = check()
        print('\n'.join(problems) if problems else 'catalogues: all good')
        sys.exit(1 if problems else 0)
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    build(sys.argv[1])
