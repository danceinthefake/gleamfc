" Vim compiler for gleamfc. `:make` compiles the project, and the quickfix list
" shows each error at its place in the .gleamfc file.

if exists('current_compiler')
  finish
endif
let current_compiler = 'gleamfc'

CompilerSet makeprg=gleam\ run\ -m\ gleamfc\ --\ compile

" The first two patterns are an error and a warning from gleamfc. The others are errors from Gleam:
"
" error: Unknown record field
"    ┌─ src/components/counter.gleamfc:42:33
CompilerSet errorformat=%f:%l:%c:\ %trror:\ %m,%f:%l:%c:\ %tarning:\ %m,%Eerror:\ %m,%Wwarning:\ %m,%C\ %#┌─%#\ %f:%l:%c\ %#,%-G%.%#
