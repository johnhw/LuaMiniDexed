-- words.lua: 2048 short words (the BIP-39 English list, cleaned: none over
-- 6 letters), for names made of random bits: 11 bits a word. The
-- session's name is two of them (hardware.session_name: "acre-ruby").
--
--   words[i]             the word for i, 1 to 2048 (bits + 1)
--   words.of(n, count)   count words for the low 11 * count bits of n,
--                        joined with "-" (n: a number below 2^53)

local list = [[
abbey abide ablaze abode abound above abroad abrupt absent absorb accept
accord acorn acre action actor actual acute adapt added adept adhere adjust
admire adobe adopt adrift advert aerial afar affect afford afresh agency
agile ago agreed ahead aim airy akin alarm album alert alibi align alive
alkali alley allied allow almond aloft alone aloud alpha alpine alter amaze
amber amend amount amuse anchor angle animal ankle annual answer anthem apex
apiece appear apple apron arcade arch ardent area arid arise armful aroma
array arrive arrow artful artist ascent ashore asleep aspect assess assist
assume astute atlas atomic attach attend attic auburn audio aura author auto
autumn avail await awaken aware awash away axes axiom axis axle baby backup
bacon badge baggy bait bakery ballad bamboo banana bank barber barge bark
barley barn barrel basalt base basil basket bath baton beacon beak beam bean
beard beauty become beech beefy beep beetle begin behalf behind beige being
belief belly belong belt bench bend benign berry berth beside bestow beta
better bid bigger bike bill binary birch birdie black blade bland blaze blend
blew blink blip bliss block bloom blot blouse blow bluff blunt blur blush
board boat body boil bold bond bonnet bonus book boom boost booth border bore
borrow bottle bought bounty bowl box brace brainy brake branch brass bravo
breath bred breeze brick bridge brief bright brim brine brisk broad bronze
brook brown brush bubble buckle budget buffet buggy build bulb bulky bumpy
bunch bundle bunk bunny bureau burrow burst bush bustle busy butler button
buyer buzz bye byte cabin cable cache cactus cage cake calf caller calmly
camera campus canary candy canine canopy canvas canyon cape carbon card
career cargo carpet carrot cart cask castle casual catch cater cattle caught
cause cease celery cell cement census cereal chain chalky champ chance chapel
charge chase chat check cheese chef cherry chess chew chic chief chilly chin
chip choir choose choppy chorus chosen chrome chunky cider cinema circus city
civil clad claim clammy clasp clause claw clay clean clerk clever click
client cliff climb clinch clip cloak clock clone closet cloth cloudy club
clue clutch coach coast coax cobalt cobra cocoa code coffee cohort coil coin
cold collar colony colt column comb comedy comic commit comply concur cone
confer consul convey cook copper copy coral cord cork corner corpus cortex
cosmos costly cosy cotton couch county coupon course cousin cover cowboy crab
crack cradle craft crag crane crater crawl creamy credit creek crest crew
crisp critic croft crop cross crowd cruise crunch crust crux cube cubic
cuckoo cuff cup curb curl curry cursor curve custom cute cycle daily daisy
dale damp dance dare darken dash data dawn day dealer debate debit debris
decade decent decide deck decor decree deduce deed deeply deer define degree
delay delete delta demo demure denote dense dental depart depend depict
deploy depot depth derive desert design desk detail detect detour device
devote dial diary dice diesel differ digest digit dinghy dinner diode direct
disco dish disk ditch divert divide dizzy docile dock doctor dog dollar
domain dome domino donate donkey donor door dorsal dose double dough dove
down dozen draft dragon drain drama drawer dream dress drew dried drift drill
drink drip driver drop drove drum dry dual duck duct duet duly dune during
dusk dusty duty dwell dyer dynamo eager eagle early earn earth easel easily
easy eaten echo eddy edge edible editor effect effort egg eighth elbow elder
elect eleven elite else elves embark emblem emerge emit employ empty enable
enamel endure energy engage engine enjoy enough ensure entail enter entire
entry envoy enzyme epic epoch equal equity erase errant error essay estate
esteem evade event every evoke evolve exact exam excess excite excuse exempt
exert exist exit expand expect export extend extra eyed fabric face facial
factor fade faint fairly falcon fall family famous fancy farm fasten fauna
feast feat fed fee fellow felt fence ferry fetch fewer fiddle field fiery
fifty figure filled film filter finale find finger finite fire firmly first
fiscal fisher fit five flag flair flame flank flap flask flat fleece flew
flick flight flint float flock floor floppy flora flower fluent fluffy fluid
flurry flush flute flux flyer foam focal focus fog foil folk follow fondly
font foot ford forest forge fork format forty forum fossil foster found
fourth fox foyer frame freely fresh fridge friend fringe frock frog front
frosty frozen frugal fruit fudge fuel fulfil fully fund funny fur fuse fusion
future fuzzy gadget gain galaxy gale gallon gamma gap garage garden garlic
gas gather gauge gaze gear geese gene genial genre gently genus ghost giant
gift giggle gilt ginger glad glance glassy gleam glee glide global glory
gloss glove glow glue goal goat golden golf gong good goose gorge gosh govern
gown grab grace grade grain grant graph grasp grate gravy greasy green grew
grey grid grill grind grip gritty groove ground grove growth guard guess
guide guild guise guitar gulf gully habit had hail half halt hamlet hammer
handle hangar happen harder hare harp hash haste hatch haul haven hawk hazel
hazy health heap hearty heater heavy hedge heel hefty height heir helium
hello helmet help herald herb herd heroic heyday hidden hide highly hill hind
hint hiss hive hobby hockey holder hollow home honest hood hook hope horn
horse host hotel hound hour house hover how huge hull human humble humid hush
hut hybrid hyphen ice icing icon ideal idiom idly ignite image immune impact
imply import inch income index indoor inert infer influx inform inlaid inlet
innate inner input insect inside intake intend invent invite invoke inward
iron island isle issue item jacket jade jaguar jargon jaw jazz jelly jerky
jet jewel job jockey joint joke jolly joyful joyous judge juice jumbo jump
jungle junior jury karate keel keen keeper kernel kettle key khaki kindly
king kite kitten knack knee knight knit knock knot know label lace ladder
laden lagoon lake lamb lamp lance land lane large larval laser last latch
latest latter laugh launch lava lavish lawn layer leader leafy league leap
learn least leave led left legacy legend legion lemon length lens lent lesson
letter level lid life lift light likely limb lime limit linen linger link
lion liquid listen lively lizard load loaf lobby locate lock locus lodge
lofty logic logo longer loop loosen lorry lotion lotus loudly lounge lovely
lowest loyal lucid lucky lull lump lunar lunch lute lyric macro magic magma
magnet mail mainly major maker malt mammal manage manner mantle manual many
maple marble march margin marina market marsh mask mason mass mast mate
matrix matter maybe maze meadow meal meant medal media meet mellow melody
melt member memory mend mentor menu mere merger merit merry mesh metal meter
method metro midday midst midway mighty mild milky mill mimic mince mine mini
mint minute mirror mirth misty mix moat mobile modem modify module moist
molar mole molten moment money month mood moon moor mortar mosaic moss mostly
moth motive motor mould mount mouse mouth move movie much muddle mule murmur
museum music mussel mutual myriad mystic myth nadir nail name napkin narrow
nation nature naval navy nearer neatly neck needle neon nest neural newly
nicely niche nickel nimble ninety ninth noble node noisy noon normal nose
note notify nought noun novel novice nozzle null number nurse nylon oak oasis
object oblige oboe obtain occupy ocean octave odd offer office offset oily
okay oldest olive omega omit once onion onset onward opaque openly opera
option oracle orange orbit orchid order organ origin ornate other otter ought
ounce outer output outset oval oven overt owl owner oxide oxygen oyster ozone
packet pact paddle page paid paint pair palace palm panel paper parade parcel
pardon parent parish park parrot partly pass pastry patent path patio patron
pause pave pawn pay peach pearl pedal peel pencil penny people pepper perch
period permit person petite petrol phase phone photo phrase piano pick picnic
piece pier pigeon pike pile pillar pilot pinch pint pipe piston pitch pivot
pixel pizza placid plain planet plasma plate player please pledge plenty plot
plug plum plunge plural plus pocket poem poetry point polar policy pollen
polo ponder pony poppy portal pose postal potato pouch pound pour powder
power praise prefix press pretty pride prime prince prior prism prize probe
profit prompt proof proper prose proton proven proxy prune public pull pulp
pulsar pump pupil puppet pure purple pursue push puzzle quaint quartz query
quest queue quick quiet quilt quirk quiver quiz quote rabbit racket radar
radish raffle raft rail rainy rally ramp random range rapid rarely rarity
rate rather ratify rattle raven react ready realm reap reason recall recess
recipe reckon record redeem reduce reed reef refer reform refuge regard
regent region reign relate relic rely remark remedy remind remove render
rental repair repeat reply report rescue resin resort rest resume retain
retina return reveal review reward rhino rhyme rhythm ribbon rice rich rider
ridge right rigid ring rinse ripen ripple rise river roar roast robe robin
robot robust rocky rod roll roof room rope rosy rotate rotor route rover row
royal rubble ruby rudder rugby ruler rumble rune rung runway rural rustic
sack saddle safari safety saga sailor salad saline salmon saloon salty salute
same sample sand sash satin sauce sauna save scale scant scarf scenic school
scope score scout scrap screen script scroll scrub seam search season seat
second secret sector secure seed seldom select self seller semi senate senior
sensor sentry sequel serene series serum server settle seven shadow shaky
shape shark shawl shear sheep shelf sherry shield shift shiny ship shire
shiver shoe shop short shout shower shrewd shrimp shrug shut shy sigh sigma
signal silent silken silver simply single sink site sixty size sketch skill
skip skirt sky slab slack slate sleeve slice slide slight slim sling slogan
slope slot slowly slug small smart smile smoky smooth snack snail snake snap
snowy snug soak soap soccer social socket soda sodium sofa soften soil solar
sold solely solid solo solve sonata song sonic sooner soothe sort sound soup
space span sparse speak speedy spell spend sphere spicy spider spiky spill
spine spiral splash split spoke sponge spoon sport spot spray spread spring
spur squash squid stable stack staff stage stair stake stall stamp stance
staple starch static stay steady steel stem step stereo stew sticky stiff
still stir stitch stock stony stop storm stout stove straw street stride
strong studio stuff sturdy style submit subtly suburb sudden sugar suit
summer sunny sunset superb supper surely surf surge survey swamp swan swarm
sway sweet swell swift swim swing swirl switch symbol syntax syrup system
tablet tacit tackle tactic tailor talent tally tame tandem tangle tank tape
target tariff task tasty tattoo taut tavern taxi teach teak tech teeth tempo
tenant tendon tennis tenor tensor tenth tenure term test text thank theme
theory thesis thick thing thirty thorn thread thrive throat thud thumb thyme
ticket tidal tidy tier tiger tight tile tilt timber time tiny tip tissue
title toad toast today token toll tomato tonal tone tongue tonic tool tooth
topaz topic torch torque toss total touch tough tour toward towel town tract
trade train tram trance travel tray treaty treble tree trek tremor trend
trial trim trio triple trophy trot trout truck truly trunk trust truth try
tube tumble tuna tundra tunic tunnel turf turn turtle tutor tweed twelve
twenty twice twin twist two tying type ultra unify union unique unite update
upheld uphill uphold upshot uptake upturn upward urban usable usage useful
user usual utmost utter vacant vacuum vague valet valid valley value valve
van vary vase vast vat vault vector veil velvet vendor veneer vent venue
verbal verge verify versus vessel viable video view villa vine vinyl violet
visa vision visual vital vivid vocal vogue voice void volley volume vote
vowel voyage waiter wake walker wallet walnut wander want warden warmth wary
wasp watch watery wave wealth wear wedge weekly weight wet whale wharf wheat
wheel while whim white wholly why widely width wild willow window wing wink
winner winter wipe wire wisdom wish witty wizard wolf wolves won wooden wool
word worker world worm worthy wrap wreath wrist writer yacht yard yarn year
yeast yellow yield yogurt yolk young youth zeal zebra zenith zero zigzag zinc
zone
]]

local M = {}
for w in list:gmatch("%a+") do M[#M + 1] = w end
assert(#M == 2048, "words.lua: not 2048 words")

function M.of(n, count)
  local out = {}
  for k = 1, count or 2 do
    out[k] = M[n % 2048 + 1]
    n = math.floor(n / 2048)
  end
  return table.concat(out, "-")
end

return M
