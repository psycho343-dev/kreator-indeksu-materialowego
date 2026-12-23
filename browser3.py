from subprocess import Popen
from time import sleep
from playwright.sync_api import sync_playwright,expect
s=Popen(['python','-m','http.server','8766','--bind','127.0.0.1'])
try:
 sleep(1)
 with sync_playwright() as p:
  b=p.chromium.launch(executable_path='/opt/pw-browsers/chromium-current/chrome-linux64/chrome',args=['--no-sandbox']); page=b.new_page(); errors=[];page.on('pageerror',lambda e:errors.append(str(e)));page.goto('http://127.0.0.1:8766'); click=lambda n:page.get_by_role('button',name=n,exact=True).click()
  expect(page.get_by_text('120',exact=True).first).to_be_visible();click('Porównanie');page.locator('#b').select_option('MON-000002');click('Porównaj');expect(page.get_by_text('Podobieństwo:',exact=False)).to_be_visible();click('Ekstrakcja');click('Analizuj');click('Przenieś po sprawdzeniu');expect(page.get_by_role('heading',name='Nowy wniosek')).to_be_visible();click('Edytor IG');click('Publikuj wersję');expect(page.locator('#msg')).to_have_text('Opublikowano IG 2');click('Workflow');click('Katalog');click('Połączenie');assert not errors,errors;print('PASS Chromium: dashboard, porownanie, ekstrakcja tekstu, formularz, publikacja IG, nawigacja.');b.close()
finally:s.terminate();s.wait()
