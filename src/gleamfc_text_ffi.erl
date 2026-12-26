%% Splits a text into characters quickly. src/gleamfc_text_ffi.mjs has the same
%% function for JavaScript.
-module(gleamfc_text_ffi).
-export([graphemes/2]).

%% These characters never join with each other: ASCII without `\r`, Latin
%% letters, punctuation such as `—`, and arrows.
-define(IS_PLAIN(Char),
    (Char < 16#80 andalso Char =/= $\r)
    orelse (Char >= 16#A0 andalso Char =< 16#2FF andalso Char =/= 16#AD)
    orelse (Char >= 16#2010 andalso Char =< 16#2027)
    orelse (Char >= 16#2190 andalso Char =< 16#21FF)).

%% `Slow` finds the characters of each Unicode text. Most lines of a component
%% have only plain characters and do not need it.
graphemes(Text, Slow) ->
    %% `\r\n` is one character.
    case {is_plain(Text), binary:match(Text, <<"\r">>)} of
        {true, _} -> characters(Text);
        {false, nomatch} -> lines(binary:split(Text, <<"\n">>, [global]), Slow);
        {false, _} -> Slow(Text)
    end.

lines([Line], Slow) -> line(Line, Slow);
lines([Line | Lines], Slow) -> line(Line, Slow) ++ [<<"\n">> | lines(Lines, Slow)].

line(Line, Slow) ->
    case is_plain(Line) of
        true -> characters(Line);
        false -> Slow(Line)
    end.

characters(Text) -> [<<Char/utf8>> || <<Char/utf8>> <= Text].

is_plain(<<Char/utf8, Rest/binary>>) when ?IS_PLAIN(Char) -> is_plain(Rest);
is_plain(Rest) -> Rest =:= <<>>.
