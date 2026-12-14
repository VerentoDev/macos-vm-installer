#!/usr/bin/env python3
"""Подставляет SMBIOS-параметры в обезличенный config.plist из OpenCore."""
import argparse
import plistlib
import uuid


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--template', required=True, help='config.template.plist')
    ap.add_argument('--out', required=True, help='куда записать готовый config.plist')
    ap.add_argument('--model', default='MacBookAir7,2')
    ap.add_argument('--serial', required=True, help='серийный номер системы')
    ap.add_argument('--mlb', required=True, help='MLB (Logic Board Serial)')
    ap.add_argument('--uuid', default=None, help='SystemUUID (по умолчанию случайный)')
    ap.add_argument('--apecid', default=None, help='ApECID (по умолчанию случайный)')
    ap.add_argument('--rom', default='00:16:CB:11:22:33',
                    help='ROM/MAC в формате XX:XX:XX:XX:XX:XX')
    a = ap.parse_args()

    with open(a.template, 'rb') as f:
        data = plistlib.load(f)

    generic = data['PlatformInfo']['Generic']
    generic['SystemProductName'] = a.model
    generic['SystemSerialNumber'] = a.serial
    generic['MLB'] = a.mlb
    generic['SystemUUID'] = (a.uuid or str(uuid.uuid4())).upper()
    generic['ROM'] = bytes.fromhex(a.rom.replace(':', '').replace('-', ''))
    data['Misc']['Security']['ApECID'] = (
        int(a.apecid) if a.apecid else uuid.uuid4().int >> 65
    )

    # Подстраховка: в готовом конфиге не должно остаться плейсхолдеров.
    rendered = plistlib.dumps(data, fmt=plistlib.FMT_BINARY)
    for marker in (b'__MODEL__', b'__SERIAL__', b'__MLB__', b'__UUID__'):
        if marker in rendered:
            raise SystemExit(f'не подставлен плейсхолдер: {marker.decode()}')

    with open(a.out, 'wb') as f:
        f.write(rendered)

    print(f'Model:  {a.model}')
    print(f'Serial: {a.serial}')
    print(f'MLB:    {a.mlb}')
    print(f'ROM:    {a.rom}')
    print(f'UUID:   {generic["SystemUUID"]}')
    print(f'ApECID: {data["Misc"]["Security"]["ApECID"]}')


if __name__ == '__main__':
    main()
