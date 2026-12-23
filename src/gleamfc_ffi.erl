%% Side effects that the Gleam standard library does not give on Erlang.
%% src/gleamfc_ffi.mjs has the same functions for JavaScript.
-module(gleamfc_ffi).
-export([run_command/2, run_capture/3, start_program/3, is_windows/0, sleep/1, exit/1, identity/1]).
-export([run_server/5, send_editor/1, send_program/2]).

%% Runs a program and waits for it. Returns {ok, Output} if the exit code is 0.
run_command(Executable, Arguments) ->
    case os:find_executable(binary_to_list(Executable)) of
        false ->
            {error, <<"Cannot find the program ", Executable/binary>>};
        Path ->
            Port = open_port(
                {spawn_executable, Path},
                [
                    {args, [binary_to_list(A) || A <- Arguments]},
                    binary,
                    exit_status,
                    stderr_to_stdout,
                    hide
                ]
            ),
            collect(Port, [])
    end.

%% Runs a program in a directory and waits for it. Returns {ExitCode, Output},
%% also when the exit code is not 0.
run_capture(Executable, Arguments, Directory) ->
    case os:find_executable(binary_to_list(Executable)) of
        false ->
            {127, <<"Cannot find the program ", Executable/binary>>};
        Path ->
            Port = open_port(
                {spawn_executable, Path},
                [
                    {args, [binary_to_list(A) || A <- Arguments]},
                    {cd, binary_to_list(Directory)},
                    binary,
                    exit_status,
                    stderr_to_stdout,
                    hide
                ]
            ),
            collect_status(Port, [])
    end.

collect_status(Port, Output) ->
    receive
        {Port, {data, Data}} ->
            collect_status(Port, [Data | Output]);
        {Port, {exit_status, Status}} ->
            {Status, iolist_to_binary(lists:reverse(Output))}
    end.

%% Starts a program in a directory and does not wait for it. Erlang gives the
%% program its own process group. Its standard input closes when this process
%% stops.
start_program(Executable, Arguments, Directory) ->
    open_port(
        {spawn_executable, os:find_executable(binary_to_list(Executable))},
        [
            {args, [binary_to_list(A) || A <- Arguments]},
            {cd, binary_to_list(Directory)},
            binary,
            hide
        ]
    ),
    nil.

is_windows() ->
    element(1, os:type()) =:= win32.

sleep(Milliseconds) ->
    timer:sleep(Milliseconds),
    nil.

collect(Port, Output) ->
    receive
        {Port, {data, Data}} ->
            collect(Port, [Data | Output]);
        {Port, {exit_status, Status}} ->
            Text = iolist_to_binary(lists:reverse(Output)),
            case Status of
                0 -> {ok, Text};
                _ -> {error, Text}
            end
    end.

exit(Code) ->
    erlang:halt(Code).

%% Returns the value without changes. src/gleamfc/component.gleam uses it.
identity(Value) ->
    Value.

%% LANGUAGE SERVER -----------------------------------------------------------

%% Starts a language server program and connects it to the editor. Each
%% function gets the program, the state, and one message, and it returns the
%% new state. The virtual machine stops when the editor or the program stops.
run_server(Executable, Arguments, State, FromEditor, FromProgram) ->
    case os:find_executable(binary_to_list(Executable)) of
        false ->
            io:put_chars(standard_error, ["gleamfc: cannot find ", Executable, "\n"]),
            erlang:halt(1);
        Path ->
            Program = open_port(
                {spawn_executable, Path},
                [{args, Arguments}, binary, stream, exit_status, hide]
            ),
            ok = io:setopts(standard_io, [binary, {encoding, latin1}]),
            Server = self(),
            spawn_link(fun() -> read_editor(Server, 0) end),
            server_loop(Program, <<>>, State, FromEditor, FromProgram)
    end.

server_loop(Program, Data, State, FromEditor, FromProgram) ->
    receive
        {editor, Text} ->
            NewState = FromEditor(Program, State, Text),
            server_loop(Program, Data, NewState, FromEditor, FromProgram);
        editor_stopped ->
            erlang:halt(0);
        {Program, {data, Chunk}} ->
            {Texts, Rest} = messages(<<Data/binary, Chunk/binary>>, []),
            NewState = lists:foldl(
                fun(Text, Current) -> FromProgram(Program, Current, Text) end,
                State,
                Texts
            ),
            server_loop(Program, Rest, NewState, FromEditor, FromProgram);
        {Program, {exit_status, Status}} ->
            erlang:halt(Status)
    end.

%% Reads the messages of the editor from the standard input.
read_editor(Server, Length) ->
    case file:read_line(standard_io) of
        {ok, Line} ->
            case string:trim(Line) of
                <<>> when Length > 0 ->
                    {ok, Text} = file:read(standard_io, Length),
                    Server ! {editor, Text},
                    read_editor(Server, 0);
                Header ->
                    read_editor(Server, content_length(Header, Length))
            end;
        _ ->
            Server ! editor_stopped
    end.

%% Splits the data of the program into complete messages and the rest.
messages(Data, Found) ->
    case binary:split(Data, <<"\r\n\r\n">>) of
        [Header, Rest] ->
            Lines = binary:split(Header, <<"\r\n">>, [global]),
            Length = lists:foldl(fun content_length/2, 0, Lines),
            case Rest of
                <<Text:Length/binary, More/binary>> ->
                    messages(More, [Text | Found]);
                _ ->
                    {lists:reverse(Found), Data}
            end;
        _ ->
            {lists:reverse(Found), Data}
    end.

content_length(Line, Default) ->
    case string:lowercase(Line) of
        <<"content-length:", Value/binary>> ->
            binary_to_integer(string:trim(Value));
        _ ->
            Default
    end.

send_editor(Text) ->
    ok = file:write(standard_io, frame(Text)),
    nil.

send_program(Program, Text) ->
    port_command(Program, frame(Text)),
    nil.

frame(Text) ->
    [<<"Content-Length: ">>, integer_to_binary(byte_size(Text)), <<"\r\n\r\n">>, Text].
