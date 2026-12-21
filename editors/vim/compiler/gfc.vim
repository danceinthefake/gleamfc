" Vim compiler for gfc. `:make` compiles the project, and the quickfix list
" shows each error at its place in the .gleamfc file.

if exists('current_compiler')
  finish
endif
let current_compiler = 'gfc'

CompilerSet makeprg=gleam\ run\ -m\ gfc\ --\ compile

" The first pattern is an error from gfc. The others are errors from Gleam:
"
" error: Unknown record field
"    ┌─ src/components/counter.gleamfc:42:33
CompilerSet errorformat=%f:%l:%c:\ %trror:\ %m,%Eerror:\ %m,%Wwarning:\ %m,%C\ %#┌─%#\ %f:%l:%c\ %#,%-G%.%#
