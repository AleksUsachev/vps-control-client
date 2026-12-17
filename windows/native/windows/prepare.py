import re, shutil, sys
from pathlib import Path
root=Path(sys.argv[1]);here=Path(__file__).parent
runner=root/'windows/runner'
shutil.copyfile(here/'app_icon.ico',runner/'resources/app_icon.ico')
p=runner/'Runner.rc';s=p.read_text(encoding='utf-8-sig')
s=re.sub(r'(VALUE "(?:FileDescription|ProductName)",\s*)"vcc_client',r'\1"VPS Control Client',s)
p.write_text(s,encoding='utf-8')
p=runner/'runner.exe.manifest';s=p.read_text()
trust='<trustInfo xmlns="urn:schemas-microsoft-com:asm.v3"><security><requestedPrivileges><requestedExecutionLevel level="requireAdministrator" uiAccess="false"/></requestedPrivileges></security></trustInfo>'
if 'requestedExecutionLevel' in s:raise SystemExit('Manifest template drift')
if s.count('</assembly>')!=1:raise SystemExit('Manifest template drift')
p.write_text(s.replace('</assembly>',trust+'\n</assembly>'))
# The custom manifest is the single source of UAC settings. MSVC must not
# also emit its default asInvoker section (mt.exe reports LNK1327 on conflict).
p=runner/'CMakeLists.txt';s=p.read_text(encoding='utf-8')
marker='apply_standard_settings(${BINARY_NAME})'
if s.count(marker)!=1 or 'MANIFESTUAC' in s:raise SystemExit('CMake template drift')
p.write_text(s.replace(marker,marker+'\nif(MSVC)\n  target_link_options(${BINARY_NAME} PRIVATE "/MANIFESTUAC:NO")\nendif()'),encoding='utf-8')
p=runner/'main.cpp';s=p.read_text()
m=re.search(r'int\s+APIENTRY\s+wWinMain\b[\s\S]*?\)\s*\{',s)
if not m:raise SystemExit('Runner template drift')
code=r'''
  HANDLE vcc_mutex = CreateMutexW(nullptr, TRUE, L"Global\\VCCDesktopRunner1");
  if (vcc_mutex == nullptr || GetLastError() == ERROR_ALREADY_EXISTS) return 21;
'''
# Keep the handle until process exit.
s=s[:m.end()]+code+s[m.end():]
p.write_text(s.replace('L"vcc_client"', 'L"VPS Control Client"'))
