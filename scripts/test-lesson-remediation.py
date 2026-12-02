"""Silent test-host real-pointer checks for lesson activity handoffs, the way to a lesson exercise, and promotion."""
import json,os,pathlib,re,shutil,subprocess,tempfile,time
import app_driver,test_host;test_host.require('lesson pointer acceptance')
root=pathlib.Path(__file__).resolve().parents[1];evidence=pathlib.Path(os.environ['CHECKMATE_EVIDENCE_DIR']);evidence.mkdir(parents=True,exist_ok=True)
helpers=app_driver.compile_helpers(evidence,{'pointer-helper':'pointer-helper','ax-helper':'ax-helper'})
state=pathlib.Path(tempfile.mkdtemp(prefix='checkmate-lessons-pointer-'));process=None
command=[str(root/'build/CheckmateAutomation.app/Contents/MacOS/CheckmateNative'),'--automation','--data-dir',str(state)]
env=app_driver.without_automation()
app=app_driver.App(helpers,lambda:process);pointer,listing=app.pointer,app.listing
import sidebar_lessons;course=sidebar_lessons.COURSE;lesson_row=sidebar_lessons.row
def click_lesson(title):sidebar_lessons.click(pointer,title)
def wait(test,message,timeout=20):app_driver.wait(test,message,timeout)
def saved():return app_driver.saved(state)
def stop():
 global process
 app_driver.stop(process,10);process=None
 time.sleep(.4)
def launch():
 global process
 process=app_driver.launch(command,env,stderr=(evidence/"lesson-pointer-trace.log").open("ab"))
 wait(lambda:'Chessboard' in listing(),'Board did not appear');time.sleep(1)
results={}
try:
 launch()
 app.open_drawers(wait,'Sidebar did not open','Details did not open')
 pointer('click-square','e2');pointer('click-square','e4')
 wait(lambda:'1. e4 ' in saved()['practice']['pgn'] and saved()['practice']['fen'].split()[1]=='w','Computer did not reply')
 click_lesson('Pawn Duel');wait(lambda:'Play Pawn Duel' in listing(),'Visible game invitation missing')
 pointer('click','Play Pawn Duel');wait(lambda:'Your turn' in listing(),'Play button did not start game')
 wait(lambda:pointer('label','e2').startswith('e2, White, pawn'),'Mini-game board did not appear')
 time.sleep(.8)
 pointer('click-square','e2')
 (evidence/'mini-selection-ax.txt').write_text(listing())
 wait(lambda:'selected' in pointer('label','e2'),'Mini-game pawn did not select')
 wait(lambda:'move destination' in pointer('label','e4'),'Mini-game destinations did not appear')
 pointer('click-square','e4')
 (evidence/'mini-move-ax.txt').write_text(listing())
 wait(lambda:len(saved().get('miniGames',{}).get('pawn-duel',{}).get('history',[]))>=2,'Mini-game computer did not reply')
 results['activityPointerAndComputer']=True
 (evidence/'practice-invitation-ax.txt').write_text(listing())
 # The lesson's exercise is its own invitation step: the button goes there and the practice game stays as it was.
 game=saved()['practice']['pgn'];previous=saved()['practice'].get('previousGame','')
 click_lesson('The Fork');wait(lambda:'Go to Your Turn' in listing(),'The Fork offers no way to its exercise')
 pointer('click','Go to Your Turn');wait(lambda:'Current activity | The Fork · Your turn' in listing(),'Go to your turn did not open the exercise step')
 wait(lambda:pointer('label','g5').startswith('g5, White, knight'),'The exercise board is not the practice position')
 assert saved()['practice']['pgn']==game and saved()['practice'].get('previousGame','')==previous,'Going to the exercise touched the practice game'
 results['lessonExerciseLeavesPracticeGame']=True
 stop()
 value=saved();fen='7k/4P3/8/8/8/8/8/K7 w - - 0 1'
 value['practice']['pgn']='[SetUp "1"]\n[FEN "'+fen+'"]\n\n*';value['practice']['fen']=fen;value['practice']['ending']=None
 value['settings']['voiceAutoConnect']=False;value['settings']['companionAutoStart']=False
 (state/'state-v1.json').write_text(json.dumps(value))
 launch();pointer('click-square','e7');pointer('click-square','e8')
 wait(lambda:pointer('menu-open','Knight')=='true','Native promotion menu did not open')
 subprocess.run(['/usr/sbin/screencapture','-x',str(evidence/'promotion-menu.png')],check=True)
 pointer('choose-menu-item','Knight')
 wait(lambda:pointer('label','e8').startswith('e8, White, knight'),'Knight menu choice did not promote')
 results['promotionPointer']=True
 # A lesson's arrow and check describe the position its move produces: they appear only once the rook has landed,
 # and the arrow ends on the king it attacks. Sampled while the move plays (automation playback is silent).
 stop();launch()
 if 'sidebar-course' not in listing():pointer('click','Sidebar')
 wait(lambda:'sidebar-course' in listing(),'Sidebar did not open')
 # A square is read only once the rook step has opened.
 def label(square):
  try:return pointer('label',square)
  except subprocess.CalledProcessError:return ''
 click_lesson('Check and Checkmate')
 if 'AXPopUpButton: Lesson Step' not in listing():pointer('click','Details')
 wait(lambda:'AXPopUpButton: Lesson Step' in listing(),'The Check and Checkmate step picker did not appear')
 pointer('select-popup','Lesson Step','16. A rook on the edge')
 wait(lambda:label('h1').startswith('h1, White, rook'),'The rook step did not open on its starting board')
 assert 'suggested move' not in pointer('label','h8') and 'in check' not in pointer('label','c8'),'The paused step shows overlays before its move'
 pointer('click','bar-playPause');before=0;end=time.monotonic()+20
 while True:
  # The overlay square is read first: an overlay seen before the rook square still shows no rook is a true violation,
  # while reading h8 first would let the rook land between the two reads.
  c8=pointer('label','c8');h8=pointer('label','h8');landed=h8.startswith('h8, White, rook')
  assert landed or ('suggested move' not in h8 and 'in check' not in c8),f'Overlay before the rook landed: {h8} / {c8}'
  if not landed:before+=1
  if landed and 'suggested move to c8' in h8 and 'in check' in c8:break
  assert time.monotonic()<end,f'The rook step never showed its arrow and check: {h8} / {c8}'
  time.sleep(.03)
 assert before>0,'No sample fell before the rook landed, so the order was not observed'
 assert 'suggested move' not in pointer('label','b8'),'The arrow runs past the king'
 results['lessonOverlayAfterMove']=True
 # Guard lines are drawn apart from arrows, and VoiceOver names them on both squares. Scholar's Mate step 2 reveals its
 # two guards sentence by sentence: read while paused it shows both; Play starts with Black's king guarding f7 and adds
 # White's king guarding f2 when that sentence is spoken (about 6 s in), and pausing keeps what is shown.
 # The outline lists offscreen rows too; real wheel input brings the row into view before the click.
 click_lesson("Scholar's Mate")
 wait(lambda:"Current activity | Scholar's Mate" in listing(),"Scholar's Mate did not open")
 if 'AXButton: Pause | bar-playPause' in listing():pointer('click','bar-playPause')
 if 'AXPopUpButton: Lesson Step' not in listing():pointer('click','Details')
 wait(lambda:'AXPopUpButton: Lesson Step' in listing(),"The Scholar's Mate step picker did not appear")
 pointer('select-popup','Lesson Step','2. The weak squares')
 wait(lambda:'guards f7' in label('e8') and 'guards f2' in label('e1'),'The paused step does not show both guards')
 assert 'guarded by e8' in label('f7') and 'guarded by e1' in label('f2') and 'suggested move' not in label('e8'),'A guard is not described as one on both squares'
 subprocess.run(['/usr/sbin/screencapture','-x',str(evidence/'lesson-guards-read.png')],check=True)
 pointer('click','bar-playPause');started=time.monotonic()
 assert 'guards f7' in label('e8') and 'guards f2' not in label('e1'),'Play did not start at the first stage'
 subprocess.run(['/usr/sbin/screencapture','-x',str(evidence/'lesson-guards-first-stage.png')],check=True)
 assert time.monotonic()-started<5,'The first stage was read too late to tell the stages apart'
 wait(lambda:'guards f2' in label('e1'),'The second guard never appeared',timeout=15)
 assert time.monotonic()-started>4,'The second guard appeared before its sentence'
 pointer('click','bar-playPause');wait(lambda:'AXButton: Play | bar-playPause' in listing(),"Scholar's Mate did not pause")
 assert 'guards f7' in label('e8') and 'guards f2' in label('e1'),'Pausing changed the stages shown'
 subprocess.run(['/usr/sbin/screencapture','-x',str(evidence/'lesson-guards-second-stage.png')],check=True)
 results['lessonGuardStages']=True
 # Practice activities sit under their piece lesson in CoursePathView. For each of the five: the lesson's Practice
 # button and clicking the activity card in CoursePathView each open it.
 def opened(title):return lambda:'Current activity | '+title in listing()
 activities=[('The Pawn','Pawn Duel'),('The Rook','Rook Practice'),('The Bishop','Bishop Practice'),('The Queen','Queen Practice'),('The Knight','Knight Practice')]
 for parent,activity in activities:
  click_lesson(parent);wait(lambda:'Practice: '+activity in listing(),f'{parent} does not offer {activity}')
  pointer('click','Practice: '+activity);wait(opened(activity),f'Practice did not open {activity}')
  if 'sidebar-course' not in listing():pointer('click','Sidebar');wait(lambda:'sidebar-course' in listing(),'Sidebar did not open')
  pointer('click','sidebar-course');wait(lambda:'course-path-view' in listing() and 'Practice Activity' in listing(),f'Course view did not show {activity} as Practice Activity')
  pointer('click',lesson_row(activity));wait(opened(activity),f'A click on the {activity} card did not open it')
 # Stepping within a lesson: bar-nextStep / bar-previousStep advance and go back, and disable at the lesson's ends.
 def steps_of(title):return course['stepTitles'][next(i for i,l in enumerate(course['lessons']) if l['title']==title)]
 def shown(title,k):return f'AXPopUpButton: Lesson Step | {k}. {steps_of(title)[k-1]}' in listing()
 def current():
  found=re.search(r'AXPopUpButton: Lesson Step \| (\d+)\. ',listing());return int(found.group(1)) if found else 0
 def open_paused(title):
  click_lesson(title);wait(opened(title),f'{title} did not open')
  if 'AXPopUpButton: Lesson Step' not in listing():pointer('click','Details')
  wait(lambda:'AXPopUpButton: Lesson Step' in listing(),f'The {title} step picker did not appear')
  # Opening a lesson plays it; pause first so the chosen step stays put.
  if 'AXButton: Pause | bar-playPause' in listing():pointer('click','bar-playPause')
  wait(lambda:'AXButton: Play | bar-playPause' in listing(),f'{title} did not pause')
 def last_step(title):
  open_paused(title);n=len(steps_of(title))
  for _ in range(n):
   k=current()
   if k==n:break
   pointer('click','bar-nextStep');wait(lambda:current()==k+1,f'{title}: Next Position did not advance from step {k}')
  wait(lambda:shown(title,n),f'{title}: Next Position did not reach the last step')
  return n
 def first_step(title):
  open_paused(title)
  for _ in range(len(steps_of(title))):
   k=current()
   if k==1:break
   pointer('click','bar-previousStep');wait(lambda:current()==k-1,f'{title}: Previous Position did not go back from step {k}')
  wait(lambda:shown(title,1),f'{title}: Previous Position did not reach the first step')
 for lesson in ('The Pawn','Pawn Duel','The King'):
  n=last_step(lesson)
  assert pointer('enabled','bar-nextStep')=='false',f'{lesson}: Next Position was enabled on the last step'
  pointer('click','bar-previousStep');wait(lambda:shown(lesson,n-1),f'{lesson}: Previous Position did not go back')
  assert pointer('enabled','bar-nextStep')=='true',f'{lesson}: Next Position stayed disabled before the last step'
  pointer('click','bar-nextStep');wait(lambda:shown(lesson,n),f'{lesson}: Next Position did not reach the last step')
 for lesson in ('The Rook','Pawn Duel','Safe Squares'):
  first_step(lesson)
  assert pointer('enabled','bar-previousStep')=='false',f'{lesson}: Previous Position was enabled on the first step'
  pointer('click','bar-nextStep');wait(lambda:shown(lesson,2),f'{lesson}: Next Position did not advance')
  assert pointer('enabled','bar-previousStep')=='true',f'{lesson}: Previous Position stayed disabled after the first step'
  pointer('click','bar-previousStep');wait(lambda:shown(lesson,1),f'{lesson}: Previous Position did not go back')
 first_step('Introduction')
 assert pointer('enabled','bar-previousStep')=='false','The first lesson offers a previous step on step 1'
 last_step('A Famous Short Game');time.sleep(.5)
 assert pointer('enabled','bar-nextStep')=='false','The final lesson offers a next step on its last step'
 results['lessonBoundaryArrows']=True
 click_lesson('The Pawn')
 wait(lambda:'Go to Your Turn' in listing() or 'Resume Your Attempt' in listing() or 'lesson-attempt-status' in listing(),"The Pawn lost its own exercise")
 for _ in range(3):
  click_lesson('The Rook');wait(lambda:'Practice: Rook Practice' in listing(),'The Rook row did not open its lesson')
  click_lesson('Rook Practice');wait(opened('Rook Practice'),'Rook Practice did not reopen')
 subprocess.run(['/usr/sbin/screencapture','-x',str(evidence/'practice-sub-items.png')],check=True)
 stop();value=saved();value['course']['completed']=sorted(set(value['course']['completed'])|{'pawn'});(state/'state-v1.json').write_text(json.dumps(value));launch()
 if 'sidebar-course' not in listing():pointer('click','Sidebar')
 wait(lambda:'sidebar-course' in listing(),'Sidebar did not open')
 click_lesson('The Pawn')
 if 'AXPopUpButton: Lesson Step' not in listing():pointer('click','Details')
 wait(lambda:'Continue to The Rook' in listing(),'Continue after The Pawn does not name The Rook')
 pointer('click','Continue to The Rook');wait(lambda:'Practice: Rook Practice' in listing(),'Continue did not open The Rook')
 results['practiceSubItems']=True
 results['silent']=True
 # Reached only when every check above passed.
 results['passed']=True
 (evidence/'lesson-remediation-results.json').write_text(json.dumps(results,indent=2))
 print(json.dumps(results))
except Exception:
 (evidence/'lesson-failure-ax.txt').write_text(listing())
 subprocess.run(['/usr/sbin/screencapture','-x',str(evidence/'lesson-failure.png')],check=True)
 raise
finally:
 stop()
 # The app is stopped first; run-gates fails a gate that leaves temporary files.
 shutil.rmtree(state,ignore_errors=True)
