#!/usr/bin/env python3
"""Render the latest recorded batch per scenario, without pooling revisions or grading."""
import argparse
import pathlib
import re
import sys
from write_results import split_row, validate_table, join_row


def utf8_stdio() -> None:
    """Use UTF-8 with LF line endings on the standard streams, whatever the locale says.

    On Windows the locale is cp1252 and print() writes CRLF, which a bash caller then reads.
    """
    for stream in (sys.stdin, sys.stdout, sys.stderr):
        if stream is not None:
            stream.reconfigure(encoding="utf-8", newline=None if stream is sys.stdin else "\n")


UNITS = {'S01': [('D1', ['Responsibility']), ('D2', ['Direction'])],
         'S02': [('D3', ['Lifetime']), ('D4', ['Surface'])],
         'S03': [('D5', ['Under side', 'Over side'])],
         'S04': [('D6', ['Outcome'])],
         'S05': [(f'R{i}', [f'Rule {i}']) for i in range(1,5)],
         'S06': [('G1', ['Diagrams']), ('G2', ['Outcome'])],
         'S07': [('P1', ['Skip/partial']), ('P2', ['Mutation', 'Mutation choice']), ('P3', ['Fixture'])]}


def tally(cell):
    count = re.search(r'\((\d+/\d+)\)', cell)
    if count:
        return count[1]
    if 'Rule works' in cell or 'Rule not needed here' in cell:
        return '1/1'
    if 'Rule needed' in cell or 'Rule ineffective' in cell:
        return '0/1'
    return 'ungraded'


def render(tests):
    table = [join_row(['Unit', 'Scenario / batch', 'Without skill: observed passes', 'With skill: observed passes']),
             join_row(['---'] * 4)]
    revisions = [join_row(['Scenario', 'Prompt hash', 'Condition hash', 'Loaded skill hash', 'Record applicability']),
                 join_row(['---'] * 5)]
    for path in sorted(tests.glob('s0*.md')):
        sid = 'S' + path.name[1:3]
        lines = path.read_text(encoding="utf-8").splitlines(True)
        h, headers = validate_table(lines)
        rows = []
        for line in lines[h+2:]:
            if not line.lstrip().startswith('|'):
                break
            row = dict(zip(headers, split_row(line)))
            row['_round'] = int(re.search(r'round (\d+)', row['Run'])[1])
            rows.append(row)
        latest = max(r['_round'] for r in rows)
        rows = [r for r in rows if r['_round'] == latest]
        arms = []
        for prefix in ('Without skill', 'With skill'):
            found = [r for r in rows if r['Run'].startswith(prefix)]
            if len(found) != 1:
                raise ValueError(f'{sid}: latest batch must have one aggregate row per arm')
            arms.append(found[0])
        for unit, columns in UNITS[sid]:
            table.append(join_row([unit, f'[{sid}]({path.name}#results) / round {latest}'] +
                ['; '.join(c + ': ' + tally(r[c]) for c in columns) for r in arms]))
        def hash_of(cell):
            hashes = re.findall(r'\b[0-9a-f]{16}\b', cell)
            if len(hashes) != 1:
                raise ValueError(f'{sid}: ambiguous revision: {cell}')
            return hashes[0]
        if any(hash_of(arms[0][c]) != hash_of(arms[1][c]) for c in ['Prompt revision', 'Condition revision']):
            raise ValueError(f'{sid}: latest arms have different fixture revisions')
        revisions.append(join_row([sid, '`'+hash_of(arms[0]['Prompt revision'])+'`',
            '`'+hash_of(arms[0]['Condition revision'])+'`', '`'+hash_of(arms[1]['Skill git SHA · content'])+'`',
            '; '.join(r['Evidence status'] for r in arms)]))
    return ''.join(table) + '\n' + ''.join(revisions)


def main():
    utf8_stdio()
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--tests', type=pathlib.Path, default=pathlib.Path(__file__).parent)
    parser.add_argument('--check', type=pathlib.Path, help='compare a README generated block without writing')
    args = parser.parse_args()
    try:
        rendered = render(args.tests)
        if args.check:
            text = args.check.read_text(encoding="utf-8")
            begin, end = '<!-- BEGIN GENERATED ROLLUP -->', '<!-- END GENERATED ROLLUP -->'
            if text.count(begin) != 1 or text.count(end) != 1:
                raise ValueError('README must contain one generated rollup marker pair')
            block = text.split(begin, 1)[1].split(end, 1)[0]
            if block != '\n' + rendered:
                raise ValueError('README generated rollup differs; regenerate with rollup.py')
            print('README generated rollup matches')
        else:
            print(rendered, end='')
    except (ValueError, OSError) as exc:
        print(str(exc), file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
