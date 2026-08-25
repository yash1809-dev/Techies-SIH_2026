import subprocess
import sys

r = subprocess.run(
    [sys.executable, 'check_localization.py'],
    capture_output=True,
    text=True,
    cwd=r'd:\InternshipProject\multibot\agri_ipm_chatbot'
)

with open('check_output.txt', 'w', encoding='utf-8') as f:
    f.write('STDOUT:\n' + r.stdout)
    f.write('\nSTDERR:\n' + r.stderr)
    f.write(f'\nReturn code: {r.returncode}\n')

print(f'Done. RC={r.returncode}')
