" Vim syntax file for gleamfc component files (.gleamfc).
"
" The markup is defined here. The script, the expressions, and the styles use
" the Gleam, CSS, and JavaScript syntax files that come with Vim and Neovim.

if exists('b:current_syntax')
  finish
endif

syntax include @gleamfcGleam syntax/gleam.vim
unlet! b:current_syntax
syntax include @gleamfcCss syntax/css.vim
unlet! b:current_syntax
syntax include @gleamfcJs syntax/javascript.vim
unlet! b:current_syntax

syntax case match
syntax sync fromstart

" Text
syntax match gleamfcEntity /&\%(amp\|lt\|gt\|quot\|apos\|nbsp\|#\d\+\|#[xX]\x\+\);/
syntax region gleamfcComment start=/<!--/ end=/-->/ contains=@Spell

" Gleam in braces. The braces of the expression itself are balanced.
syntax region gleamfcExpression matchgroup=gleamfcBrace start=/{\%(#\%((\)\@!\|[:\/@]\)\@!/ end=/}/ contains=gleamfcNestedBraces,@gleamfcGleam
syntax region gleamfcBlock matchgroup=gleamfcKeyword start=/{\%(#\%(if\|each\|case\|key\|slot\|view\)\|:else if\|:else\|:is\|@render\|@let\)\>/ end=/}/ contains=gleamfcNestedBraces,@gleamfcGleam,gleamfcIs
syntax match gleamfcIs /\%(\s\|^\)\@1<=is\%(\s\|$\)\@=/ contained
syntax match gleamfcKeyword /{\/\%(if\|each\|case\|key\|slot\|view\)\s*}/
syntax region gleamfcNestedBraces start=/{/ end=/}/ contained transparent contains=gleamfcNestedBraces,@gleamfcGleam

" Tags
syntax region gleamfcTag matchgroup=gleamfcTagDelimiter start=/<\/\?\ze[[:alpha:].]/ end=/\/\?>/ contains=@gleamfcTagContent
syntax cluster gleamfcTagContent contains=gleamfcTagName,gleamfcComponent,gleamfcTagError,gleamfcAttribute,gleamfcEvent,gleamfcValue,gleamfcExpression,gleamfcBlock,gleamfcKeyword
syntax match gleamfcAttribute /[^[:space:]"'<>\/={}]\+/ contained
syntax match gleamfcEvent /\<\%(on\|class\|style\):[A-Za-z-][A-Za-z0-9_-]*\%(\.[a-z_]\+\%((\d*)\)\?\)*/ contained
syntax match gleamfcTagName /\%(<\/\?\)\@2<=\l[A-Za-z0-9_:-]*/ contained
syntax match gleamfcComponent /\%(<\/\?\)\@2<=\%(\l[A-Za-z0-9_-]*\)\?\.[A-Za-z0-9_.-]\+/ contained
syntax match gleamfcTagError /\%(<\/\?\)\@2<=\u[A-Za-z0-9_.:-]*/ contained
syntax region gleamfcValue start=/"/ end=/"/ contained contains=gleamfcExpression,gleamfcEntity
syntax region gleamfcValue start=/'/ end=/'/ contained contains=gleamfcExpression,gleamfcEntity

" Blocks and raw text elements. A script is Gleam if it starts at column 1 and
" has no src or type attribute, or if it has an attribute that only gleamfc uses.
" `keepend` ends the block at its closing tag, also if a string in the code is
" not closed yet.
syntax region gleamfcStyle start=/<style\%(\_s\|>\)\@=/ end=/<\/style\s*>/ keepend contains=gleamfcRawTag,gleamfcRawEnd,@gleamfcCss
syntax region gleamfcJavaScript start=/<script\%(\_s\|>\)\@=/ end=/<\/script\s*>/ keepend contains=gleamfcRawTag,gleamfcRawEnd,@gleamfcJs
syntax region gleamfcScript start=/^<script\%(\_s\|>\)\@=\%([^>]*\s\%(src\|type\)=\)\@!/ end=/<\/script\s*>/ keepend contains=gleamfcRawTag,gleamfcRawEnd,@gleamfcGleam
syntax region gleamfcScript start=/<script\s\%([^>]*\<\%(args=\|component=\|lang=["']gleam\)\)\@=/ end=/<\/script\s*>/ keepend contains=gleamfcRawTag,gleamfcRawEnd,@gleamfcGleam
syntax region gleamfcRawTag matchgroup=gleamfcTagDelimiter start=/<\ze\%(script\|style\)\%(\_s\|>\)/ end=/>/ contained contains=gleamfcArgs,@gleamfcTagContent
syntax region gleamfcRawEnd matchgroup=gleamfcTagDelimiter start=/<\/\ze\%(script\|style\)\s*>/ end=/>/ contained contains=gleamfcTagName

" The args attribute holds a Gleam parameter list.
syntax region gleamfcArgs matchgroup=gleamfcAttribute start=/\<args="/ end=/"/ contained contains=gleamIdentifier,gleamKeyword,gleamOperator,gleamString,gleamNumber
syntax region gleamfcArgs matchgroup=gleamfcAttribute start=/\<args='/ end=/'/ contained contains=gleamIdentifier,gleamKeyword,gleamOperator,gleamString,gleamNumber

highlight default link gleamfcEntity Special
highlight default link gleamfcComment Comment
highlight default link gleamfcBrace Delimiter
highlight default link gleamfcKeyword Keyword
highlight default link gleamfcIs Keyword
highlight default link gleamfcTagDelimiter Delimiter
highlight default link gleamfcTagName Tag
highlight default link gleamfcComponent Function
highlight default link gleamfcTagError Error
highlight default link gleamfcAttribute Identifier
highlight default link gleamfcEvent Special
highlight default link gleamfcValue String

let b:current_syntax = 'gleamfc'
