/// Every command the bundled MathJax knows, with the number of `{}` arguments it takes and its character if it is a
/// plain symbol. Five arguments stands for commands that only work in a special form, such as `\left` or `\kern`.
///
/// Generated: `UPDATE_LATEX_TABLE=1 swift test --filter testTableMatchesTheBundledMathJax` writes this file again.
enum LaTeXCommandTable {
    static let source = #"""
Aboxed 5
And 0 &
ArrowBetweenLines 5
Arrowvert 0 ‖
Bbb 1
Bbbk 0 k
Big 5
Bigg 5
Biggl 5
Biggm 5
Biggr 5
Bigl 5
Bigm 5
Bigr 5
Box 0 ◻
Bumpeq 0 ≎
Cap 0 ⋒
Colonapprox 0
Coloneq 0
Coloneqq 0
Colonsim 0
Cup 0 ⋓
DeclareMathOperator 2
DeclarePairedDelimiter 3
DeclarePairedDelimiterX 4
DeclarePairedDelimiterXPP 5
DeclarePairedDelimiters 3
DeclarePairedDelimitersX 4
DeclarePairedDelimitersXPP 5
Delta 0 Δ
Diamond 0 ◊
Doteq 0 ≑
Downarrow 0 ⇓
Eqcolon 0
Eqqcolon 0
Finv 0 Ⅎ
Game 0 ⅁
Gamma 0 Γ
Huge 0
Im 0 ℑ
Join 0 ⋈
LARGE 0
LaTeX 0
Lambda 0 Λ
Large 0
Leftarrow 0 ⇐
Leftrightarrow 0 ⇔
Lleftarrow 0 ⇚
Longleftarrow 0 ⟸
Longleftrightarrow 0 ⟺
Longrightarrow 0 ⟹
Lsh 0 ↰
MTFlushSpaceAbove 5
MTFlushSpaceBelow 5
MTThinColon 0
MoveEqLeft 5
Omega 0 Ω
Phi 0 Φ
Pi 0 Π
Pr 0
Psi 0 Ψ
Re 0 ℜ
Rightarrow 0 ⇒
Rrightarrow 0 ⇛
Rsh 0 ↱
Rule 5
S 0 §
Sigma 0 Σ
Space 5
Subset 0 ⋐
Supset 0 ⋑
TeX 0
Theta 0 Θ
Tiny 0
Uparrow 0 ⇑
Updownarrow 0 ⇕
Upsilon 0 Υ
Vdash 0 ⊩
Vert 0 ‖
Vvdash 0 ⊪
Xi 0 Ξ
above 5
abovewithdelims 5
acute 1
adjustlimits 5
aleph 0 ℵ
alpha 0 α
amalg 0 ⨿
angle 0 ∠
approx 0 ≈
approxeq 0 ≊
arccos 0
arcsin 0
arctan 0
arg 0
array 1
arrowvert 0 ⏐
ast 0 ∗
asymp 0 ≍
atop 0
atopwithdelims 5
backepsilon 0 ∍
backprime 0 ‵
backsim 0 ∽
backsimeq 0 ⋍
backslash 0 ∖
bar 1
barwedge 0 ⊼
bbFont 0
bcancel 1
because 0 ∵
begin 5
beta 0 β
beth 0 ℶ
between 0 ≬
bf 0
big 5
bigcap 0 ⋂
bigcirc 0 ◯
bigcup 0 ⋃
bigg 5
biggl 5
biggm 5
biggr 5
bigl 5
bigm 5
bigodot 0 ⨀
bigoplus 0 ⨁
bigotimes 0 ⨂
bigr 5
bigsqcup 0 ⨆
bigstar 0 ★
bigtimes 0
bigtriangledown 0 ▽
bigtriangleup 0 △
biguplus 0 ⨄
bigvee 0 ⋁
bigwedge 0 ⋀
binom 2
blacklozenge 0 ⧫
blacksquare 0 ◼
blacktriangle 0 ▴
blacktriangledown 0 ▾
blacktriangleleft 0 ◂
blacktriangleright 0 ▸
bmod 0
boldsymbol 1
bot 0 ⊥
bowtie 0 ⋈
boxdot 0 ⊡
boxed 1
boxminus 0 ⊟
boxplus 0 ⊞
boxtimes 0 ⊠
brace 0
bracevert 0 ⎪
brack 0
breve 1
buildrel 5
bullet 0 ∙
bumpeq 0 ≏
cal 0
cancel 1
cancelto 2
cap 0 ∩
cases 1
cdot 0 ⋅
cdotp 0 ⋅
cdots 0 ⋯
centercolon 0
centerdot 0 ⋅
cfrac 2
check 1
checkmark 0 ✓
chi 0 χ
choose 0
circ 0 ∘
circeq 0 ≗
circlearrowleft 0 ↺
circlearrowright 0 ↻
circledR 0 ®
circledS 0 Ⓢ
circledast 0 ⊛
circledcirc 0 ⊚
circleddash 0 ⊝
clap 1
clubsuit 0 ♣
colon 0 :
colonapprox 0
coloneq 0
coloneqq 0
colonsim 0
color 1
colorbox 2
complement 0 ∁
cong 0 ≅
coprod 0 ∐
cos 0
cosh 0
cot 0
coth 0
cr 5
cramped 1
crampedclap 1
crampedllap 1
crampedrlap 1
crampedsubstack 1
csc 0
cup 0 ∪
curlyeqprec 0 ⋞
curlyeqsucc 0 ⋟
curlyvee 0 ⋎
curlywedge 0 ⋏
curvearrowleft 0 ↶
curvearrowright 0 ↷
dagger 0 †
daleth 0 ℸ
dashleftarrow 0 ⇠
dashrightarrow 0 ⇢
dashv 0 ⊣
dbinom 2
dblcolon 0
ddagger 0 ‡
ddddot 1
dddot 1
ddot 1
ddots 0 ⋱
def 5
definecolor 5
deg 0
delta 0 δ
det 0
dfrac 2
diagdown 0 ╲
diagup 0 ╱
diamond 0 ⋄
diamondsuit 0 ♢
digamma 0 ϝ
dim 0
displaylines 1
displaystyle 0
div 0 ÷
divideontimes 0 ⋇
divsymbol 0 ÷
dot 1
doteq 0 ≐
doteqdot 0 ≑
dotplus 0 ∔
dots 0
dotsb 0 ⋯
dotsc 0 …
dotsi 0 ⋯
dotsm 0 ⋯
dotso 0 …
doublebarwedge 0 ⩞
doublecap 0 ⋒
doublecup 0 ⋓
downarrow 0 ↓
downdownarrows 0 ⇊
downharpoonleft 0 ⇃
downharpoonright 0 ⇂
ell 0 ℓ
emptyset 0 ∅
end 5
enspace 0
epsilon 0 ϵ
eqalign 1
eqalignno 1
eqcirc 0 ≖
eqcolon 0
eqqcolon 0
eqref 1
eqsim 0 ≂
eqslantgtr 0 ⪖
eqslantless 0 ⪕
equiv 0 ≡
eta 0 η
eth 0 ð
exists 0 ∃
exp 0
fallingdotseq 0 ≒
fbox 1
fcolorbox 3
flat 0 ♭
forall 0 ∀
frac 2
frak 0
framebox 1
frown 0 ⌢
gamma 0 γ
gcd 0
ge 0 ≥
genfrac 5
geq 0 ≥
geqq 0 ≧
geqslant 0 ⩾
gets 0 ←
gg 0 ≫
ggg 0 ⋙
gggtr 0 ⋙
gimel 0 ℷ
gnapprox 0 ⪊
gneq 0 ⪈
gneqq 0 ≩
gnsim 0 ⋧
grave 1
gt 0 >
gtrapprox 0 ⪆
gtrdot 0 ⋗
gtreqless 0 ⋛
gtreqqless 0 ⪌
gtrless 0 ≷
gtrsim 0 ≳
gvertneqq 0 ≩
hat 1
hbar 0 ℏ
hbox 1
hdashline 5
heartsuit 0 ♡
hfil 5
hfill 5
hfilll 5
hline 5
hom 0
hookleftarrow 0 ↩
hookrightarrow 0 ↪
hphantom 1
hskip 5
hslash 0 ℏ
hspace 5
huge 0
idotsint 0
iff 0
iiiint 0 ⨌
iiint 0 ∭
iint 0 ∬
imath 0 ı
impliedby 0
implies 0
in 0 ∈
inf 0
infty 0 ∞
injlim 0
int 0 ∫
intercal 0 ⊺
intop 0 ∫
iota 0 ι
it 0
jmath 0 ȷ
kappa 0 κ
ker 0
kern 5
lVert 0 ‖
label 1
lambda 0 λ
land 0 ∧
langle 0 ⟨
large 0
lbrace 0 {
lbrack 0 [
lceil 0 ⌈
ldotp 0 .
ldots 0 …
le 0 ≤
leadsto 0 ⇝
left 5
leftarrow 0 ←
leftarrowtail 0 ↢
leftharpoondown 0 ↽
leftharpoonup 0 ↼
leftleftarrows 0 ⇇
leftrightarrow 0 ↔
leftrightarrows 0 ⇆
leftrightharpoons 0 ⇋
leftrightsquigarrow 0 ↭
leftroot 5
leftthreetimes 0 ⋋
leq 0 ≤
leqalignno 1
leqq 0 ≦
leqslant 0 ⩽
lessapprox 0 ⪅
lessdot 0 ⋖
lesseqgtr 0 ⋚
lesseqqgtr 0 ⪋
lessgtr 0 ≶
lesssim 0 ≲
let 5
lfloor 0 ⌊
lg 0
lgroup 0 ⟮
lhd 0 ⊲
lim 0
liminf 0
limits 5
limsup 0
ll 0 ≪
llap 1
llcorner 0 ⌞
lll 0 ⋘
llless 0 ⋘
lmoustache 0 ⎰
ln 0
lnapprox 0 ⪉
lneq 0 ⪇
lneqq 0 ≨
lnot 0 ¬
lnsim 0 ⋦
log 0
longleftarrow 0 ⟵
longleftrightarrow 0 ⟷
longmapsto 0 ⟼
longrightarrow 0 ⟶
looparrowleft 0 ↫
looparrowright 0 ↬
lor 0 ∨
lower 5
lozenge 0 ◊
lparen 0 (
lrcorner 0 ⌟
lt 0 <
ltimes 0 ⋉
lvert 0 |
lvertneqq 0 ≨
maltese 0 ✠
mapsto 0 ↦
mathbb 1
mathbf 1
mathbfcal 1
mathbffrak 1
mathbfit 1
mathbfscr 1
mathbfsf 1
mathbfsfit 1
mathbfsfup 1
mathbfup 1
mathbin 1
mathcal 1
mathchoice 4
mathclap 1
mathclose 1
mathfrak 1
mathinner 1
mathit 1
mathllap 1
mathmakebox 1
mathmbox 1
mathnormal 1
mathop 1
mathopen 1
mathord 1
mathpunct 1
mathrel 1
mathring 1
mathrlap 1
mathrm 1
mathscr 1
mathsf 1
mathsfit 1
mathsfup 1
mathstrut 0
mathtoolsset 5
mathtt 1
mathup 1
matrix 1
max 0
mbox 1
measuredangle 0 ∡
mho 0 ℧
mid 0 ∣
middle 5
min 0
mit 0
mkern 5
mmlToken 5
mod 1
models 0 ⊨
moveleft 5
moveright 5
mp 0 ∓
mskip 5
mspace 5
mu 0 μ
multimap 0 ⊸
nLeftarrow 0 ⇍
nLeftrightarrow 0 ⇎
nRightarrow 0 ⇏
nVDash 0 ⊯
nVdash 0 ⊮
nabla 0 ∇
natural 0 ♮
ncong 0 ≇
ndownarrow 0
ne 0 ≠
nearrow 0 ↗
neg 0 ¬
negmedspace 0
negthickspace 0
negthinspace 0
neq 0 ≠
newcommand 2
newenvironment 3
newline 0
newtagform 3
nexists 0 ∄
ngeq 0 ≱
ngeqq 0 ≱
ngeqslant 0 ⪈
ngtr 0 ≯
ni 0 ∋
nleftarrow 0 ↚
nleftrightarrow 0 ↮
nleq 0 ≰
nleqq 0 ≰
nleqslant 0 ⪇
nless 0 ≮
nmid 0 ∤
nobreakspace 0
nolimits 5
nonscript 0
nonumber 0
normalsize 0
not 0
notChar 0 ⧸
notag 0
notin 0 ∉
nparallel 0 ∦
nprec 0 ⊀
npreceq 0 ⋠
nrightarrow 0 ↛
nshortmid 0 ∤
nshortparallel 0 ∦
nsim 0 ≁
nsubseteq 0 ⊈
nsubseteqq 0 ⊈
nsucc 0 ⊁
nsucceq 0 ⋡
nsupseteq 0 ⊉
nsupseteqq 0 ⊉
ntriangleleft 0 ⋪
ntrianglelefteq 0 ⋬
ntriangleright 0 ⋫
ntrianglerighteq 0 ⋭
nu 0 ν
nuparrow 0
nvDash 0 ⊭
nvdash 0 ⊬
nwarrow 0 ↖
odot 0 ⊙
oint 0 ∮
oldstyle 0
omega 0 ω
omicron 0 ο
ominus 0 ⊖
operatorname 1
oplus 0 ⊕
ordinarycolon 0
oslash 0 ⊘
otimes 0 ⊗
over 0
overbrace 1
overbracket 1
overleftarrow 1
overleftrightarrow 1
overline 1
overparen 1
overrightarrow 1
overset 2
overunderset 3
overwithdelims 5
owns 0 ∋
parallel 0 ∥
partial 0 ∂
perp 0 ⊥
phantom 1
phi 0 ϕ
pi 0 π
pitchfork 0 ⋔
pm 0 ±
pmatrix 1
pmb 1
pmod 1
pod 1
prec 0 ≺
precapprox 0 ⪷
preccurlyeq 0 ≼
preceq 0 ⪯
precnapprox 0 ⪹
precneqq 0 ⪵
precnsim 0 ⋨
precsim 0 ≾
prescript 3
prime 0 ′
prod 0 ∏
projlim 0
propto 0 ∝
psi 0 ψ
qquad 0
quad 0
rVert 0 ‖
raise 5
rangle 0 ⟩
rbrace 0 }
rbrack 0 ]
rceil 0 ⌉
ref 1
refeq 1
renewcommand 2
renewenvironment 3
renewtagform 3
restriction 0 ↾
rfloor 0 ⌋
rgroup 0 ⟯
rhd 0 ⊳
rho 0 ρ
right 5
rightarrow 0 →
rightarrowtail 0 ↣
rightharpoondown 0 ⇁
rightharpoonup 0 ⇀
rightleftarrows 0 ⇄
rightleftharpoons 0 ⇌
rightrightarrows 0 ⇉
rightsquigarrow 0 ⇝
rightthreetimes 0 ⋌
risingdotseq 0 ≓
rlap 1
rm 0
rmoustache 0 ⎱
root 5
rparen 0 )
rtimes 0 ⋊
rule 5
rvert 0 |
scr 0
scriptscriptstyle 0
scriptsize 0
scriptstyle 0
searrow 0 ↘
sec 0
setminus 0 ∖
sf 0
sharp 0 ♯
shortmid 0 ∣
shortparallel 0 ∥
shortvdotswithin 5
shoveleft 5
shoveright 5
sideset 3
sigma 0 σ
sim 0 ∼
simeq 0 ≃
sin 0
sinh 0
skew 5
small 0
smallfrown 0 ⌢
smallint 0 ∫
smallsetminus 0 ∖
smallsmile 0 ⌣
smash 1
smile 0 ⌣
space 0
spadesuit 0 ♠
sphericalangle 0 ∢
splitdfrac 2
splitfrac 2
sqcap 0 ⊓
sqcup 0 ⊔
sqrt 1
sqsubset 0 ⊏
sqsubseteq 0 ⊑
sqsupset 0 ⊐
sqsupseteq 0 ⊒
square 0 ◻
stackbin 2
stackrel 2
star 0 ⋆
strut 0
subset 0 ⊂
subseteq 0 ⊆
subseteqq 0 ⫅
subsetneq 0 ⊊
subsetneqq 0 ⫋
substack 1
succ 0 ≻
succapprox 0 ⪸
succcurlyeq 0 ≽
succeq 0 ⪰
succnapprox 0 ⪺
succneqq 0 ⪶
succnsim 0 ⋩
succsim 0 ≿
sum 0 ∑
sup 0
supset 0 ⊃
supseteq 0 ⊇
supseteqq 0 ⫆
supsetneq 0 ⊋
supsetneqq 0 ⫌
surd 0 √
swarrow 0 ↙
symbb 1
symbf 1
symbfcal 1
symbffrak 1
symbfit 1
symbfscr 1
symbfsf 1
symbfsfit 1
symbfsfup 1
symbfup 1
symcal 1
symfrak 1
symit 1
symnormal 1
symrm 1
symscr 1
symsf 1
symsfit 1
symsfup 1
symtt 1
symup 1
tag 1
tan 0
tanh 0
tau 0 τ
tbinom 2
text 1
textbf 1
textclap 1
textcolor 2
textit 1
textllap 1
textnormal 1
textrlap 1
textrm 1
textsf 1
textstyle 0
texttt 1
textup 1
tfrac 2
therefore 0 ∴
theta 0 θ
thickapprox 0 ≈
thicksim 0 ∼
thinspace 0
tilde 1
times 0 ×
tiny 0
to 0 →
top 0 ⊤
triangle 0 △
triangledown 0 ▽
triangleleft 0 ◃
trianglelefteq 0 ⊴
triangleq 0 ≜
triangleright 0 ▹
trianglerighteq 0 ⊵
tt 0
twoheadleftarrow 0 ↞
twoheadrightarrow 0 ↠
ulcorner 0 ⌜
underbrace 1
underbracket 1
underleftarrow 1
underleftrightarrow 1
underline 1
underparen 1
underrightarrow 1
underset 2
unlhd 0 ⊴
unrhd 0 ⊵
uparrow 0 ↑
updownarrow 0 ↕
upharpoonleft 0 ↿
upharpoonright 0 ↾
uplus 0 ⊎
uproot 5
upsilon 0 υ
upuparrows 0 ⇈
urcorner 0 ⌝
usetagform 1
vDash 0 ⊨
varDelta 0 Δ
varGamma 0 Γ
varLambda 0 Λ
varOmega 0 Ω
varPhi 0 Φ
varPi 0 Π
varPsi 0 Ψ
varSigma 0 Σ
varTheta 0 Θ
varUpsilon 0 Υ
varXi 0 Ξ
varepsilon 0 ε
varinjlim 0
varkappa 0 ϰ
varliminf 0
varlimsup 0
varnothing 0 ∅
varphi 0 φ
varpi 0 ϖ
varprojlim 0
varpropto 0 ∝
varrho 0 ϱ
varsigma 0 ς
varsubsetneq 0 ⊊
varsubsetneqq 0 ⫋
varsupsetneq 0 ⊋
varsupsetneqq 0 ⫌
vartheta 0 ϑ
vartriangle 0 △
vartriangleleft 0 ⊲
vartriangleright 0 ⊳
vcenter 1
vdash 0 ⊢
vdots 0 ⋮
vdotswithin 5
vec 1
vee 0 ∨
veebar 0 ⊻
vert 0 |
vphantom 1
wedge 0 ∧
widehat 1
widetilde 1
wp 0 ℘
wr 0 ≀
xLeftarrow 1
xLeftrightarrow 1
xRightarrow 1
xcancel 1
xhookleftarrow 1
xhookrightarrow 1
xi 0 ξ
xleftarrow 1
xleftharpoondown 1
xleftharpoonup 1
xleftrightarrow 1
xleftrightharpoons 1
xmapsto 1
xmathstrut 5
xrightarrow 1
xrightharpoondown 1
xrightharpoonup 1
xrightleftharpoons 1
yen 0 ¥
zeta 0 ζ
"""#
}
