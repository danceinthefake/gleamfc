" Vim filetype plugin for gleamfc component files (.gleamfc).

if exists('b:did_ftplugin')
  finish
endif
let b:did_ftplugin = 1

setlocal commentstring=<!--\ %s\ -->
setlocal comments=s:<!--,e:-->
setlocal matchpairs+=<:>
setlocal suffixesadd=.gleamfc,.gleam
setlocal expandtab shiftwidth=2 softtabstop=2
let b:undo_ftplugin = 'setlocal commentstring< comments< matchpairs< suffixesadd< expandtab< shiftwidth< softtabstop<'

if !exists('current_compiler')
  compiler gleamfc
  let b:undo_ftplugin ..= ' | compiler make'
endif
