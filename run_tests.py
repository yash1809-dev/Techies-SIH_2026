import subprocess
import sys

r = subprocess.run(
    [sys.executable, '-m', 'pytest', 'tests/test_ipm_engine.py', '--tb=short', '-v'],
    capture_output=True,
    text=True,
    cwd=r'd:\InternshipProject\multibot\agri_ipm_chatbot'
)

with open('test_output.txt', 'w', encoding='utf-8') as f:
    f.write('STDOUT:\n')
    f.write(r.stdout)
    f.write('\nSTDERR:\n')
    f.write(r.stderr)
    f.write(f'\nReturn code: {r.returncode}\n')

print(f'Done. Return code: {r.returncode}')
