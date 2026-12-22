:- module(inprog,[]).

:- multifile r_clause/2.
:- dynamic r_clause/2.
:- discontiguous r_clause/2, tr/3, eval/5.

% ============================================================================
% INITIAL ENVIRONMENT
% ============================================================================
% Environments Env = (D, M, S): globals D (EVM variables and user-defined
% globals), memory M, and the frame S of the current function.

% initGLB(-D, -Cns): EVM variables free, user-defined globals set to 0
initGLB(Env,C) :-
    evm_globals(EG),
    free_vars(EG, EnvFree),   % all EVM variables are free
    evm_ranges(EnvFree, C1),
    globals(Gs),
    zero_init(Gs, EnvZero,C2), % all user-defined globals are 0
    append(EnvFree,EnvZero, Env),
    append(C1,C2, C).

% evm_ranges(+D, -Cns): the EVM variables in D are words, or addresses
evm_ranges([], []).
evm_ranges([(K,V)|D], Cns) :-
    ( address_var(K) -> address_range(V, C1) ; word_range(V, C1) ),
    evm_ranges(D, C2),
    append(C1,C2, Cns).

% address_var(?K): the EVM variable K is an address
address_var(address).
address_var('msg.sender').
address_var(tsender).      % tx.origin
address_var(mbeneficiary). % block.coinbase

% initLOC(-S): empty local environment
initLOC([]).

% initMEM(-M, -Cns): every memory location set to 0
initMEM(Env,C) :-
    memory(F),
    zero_init(F, Env,C).

% initEVM(-D, -Cns): every EVM variable set to 0
initEVM(Env,C) :-
    evm_globals(E),
    zero_init(E, Env,C).

% freeEVM(-D): every EVM variable free
freeEVM(Env) :-
    evm_globals(E),
    free_vars(E, Env).

% free_vars(+Ids, -Env): environment of free variables
free_vars([], []).
free_vars([Id|Ids], [(Id,_)|Gs]):-
    free_vars(Ids, Gs).

% zero_init(+Ids, -Env, -Cns): environment of variables set to 0
zero_init([], [],[]).
zero_init([Id|Ids], [(Id,V)|Gs],[V=0|Vs]):-
    zero_init(Ids, Gs,Vs).

% ============================================================================
% CONFIGURATIONS
% ============================================================================

% ----------------------------------------------------------------------------
% Initial configuration: the contract is deployed by start_contract
r_clause(
    initConf( Cf0 ), [
        initConf_env1(Env1,_),
        %%% FROM start_contract
        startPP(L1),
        at(L1,C1),
        %%% TO   end of start_contract -- contract deployed on the blockchain
        nextlab(L1,L2),
        at(L2,C2),
        initConf_env2(Env1, Env2),
        %%% deployed
        reachable(cf(cmd(L1,C1),Env1),cf(cmd(L2,C2),Env2)),
        prop(Env2, Cf0,_)
    ]
).

startPP('start_contract').

initConf_env1(Env1,C) :-
    initGLB(D,C1),
    initMEM(M,C2),
    initLOC(S),
    update((D,M,S),'msg.value',V,Env1),
    append(C1,C2,C3),
    append(C3,[V=0],C).

initConf_env2(Env1, Env2) :-
    Env1 = (D,M,S),
    copy_term((D,M),(CpyD,CpyM)),
    Env2 = (CpyD,CpyM,S). % same local environment (function without ret)

% ----------------------------------------------------------------------------
% Error configuration
r_clause(
    errorConf(cf(cmd(_,_),Env1),cf(cmd('panic_error_0x01',abort),Env2)), [
        copy_term(Env1,Env2)
    ]
).

% ----------------------------------------------------------------------------
% enabled(+L): L is not the entry point of subO_panic_error_0x01
enabled(L) :-
    fun('subO_panic_error_0x01',_,_,L),
    !,
    fail.
enabled(_).

% ============================================================================
% INCORRECTNESS AND REACHABILITY
% ============================================================================
r_clause(incorrect, [
    initConf(Cf1),
    reachable(Cf1,Cf2),
    errorConf(Cf1,Cf2)
]).

% ----------------------------------------------------------------------------
% Reachability: base case
r_clause(
    reachable(Cfg,Cfg), [
]).

% Reachability: recursive case
r_clause(
  reachable(Cfg1,Cfg3), [
    tr(Cfg1,Cfg2,_Cns),
    reachable(Cfg2,Cfg3)
]).

% ============================================================================
% LOOKUP
% ============================================================================
% lookup_evm(+L, +K, +Env, -V): V is the value of the EVM variable K, read at
% label L
lookup_evm(L, K, (D,_,_), V) :-
    check_evm(L,K),
    lookup_list(K,D, V).

% lookup_list(+I, +L, -V): V is the value of the key I in the list of pairs L
lookup_list(I,[(J,V)|_], V) :-
    I == J.
lookup_list(I,[(J,_)|L], V) :-
    I \== J,
    lookup_list(I,L, V).

% ============================================================================
% UPDATE
% ============================================================================
% update(+Env0, +K, +NV, -Env): Env0 with the location K set to NV

% update for storage locations
update((D,M,S),off(K),NV, (D1,M,S)) :-
    check_tracked(none,K,D,storage),
    update_list(D,K,NV, D1).
% update for memory locations
update((D,M,S),mem(K),NV, (D,M1,S)) :-
    check_tracked(none,K,M,memory),
    update_list(M,K,NV, M1).
% update for EVM variables
update((D,M,S),K,NV, (D1,M,S)) :-
    atom(K),
    check_evm(none,K),
    update_list(D,K,NV, D1).
% update for local variables
update((D,M,S),var(K),NV, (D,M,S1)) :-
    update_list(S,K,NV, S1).

% update_list(+L0, +K, +NV, -L): L0 with the value of the key K set to NV
update_list([(I,_)|E],I,NV, [(I,NV)|E]).
update_list([(I,V)|E],J,NV, [(I,V)|E1]) :-
    I \= J,
    update_list(E,J,NV, E1).

% is_evm(+K): K is an EVM variable
is_evm(K) :-
    atom(K),
    evm_globals(E),
    member(K,E).

% update_off(+Env0, ?K, +NV, -Env): Env0 with the integer storage slot K set
% to NV; if K is unbound, the slot is chosen nondeterministically
update_off((D,M,S),V,NV, (D1,M,S)) :-
    update_list_off(D,V,NV, D1).

update_list_off([(I,_)|E],I,NV, [(I,NV)|E]) :-
    integer(I).
update_list_off([(I,V)|E],J,NV, [(I,V)|E1]) :-
    update_list_off(E,J,NV, E1).

% ============================================================================
% UNTRACKED ADDRESSES AND EVM VARIABLES
% ============================================================================
% The tracked addresses are those listed by globals/1 and memory/1, and the
% tracked EVM variables those listed by evm_globals/1. Using any other one is
% a mistake in the specification: VeriMAP stops with an error.

% The error says where the mistake is, if the label L of the command is known
% (L is none in eval_arg/4 and update/4, which do not have it).

% check_tracked(+L, +K, +Cells, +Area): the address K is a key of the list of
% pairs Cells; otherwise stop with an error. Area is storage or memory.
check_tracked(_L,K,Cells,_Area) :-
    member((I,_),Cells), I == K,
    !.
check_tracked(L,K,_Cells,Area) :-
    ( Area = storage -> List = globals ; List = memory ),
    location(L,At),
    io:map_error(format('untracked ~w address 0x~16r~w: add it to ~w/1',[Area,K,At,List])).

% check_address(+L, +A, +Env): the address A, off(K) or mem(K), is tracked;
% nothing to check if K is unbound (any tracked address)
check_address(_L,A,_Env) :-
    arg(1,A,K), var(K),
    !.
check_address(L,off(K),(D,_,_)) :-
    check_tracked(L,K,D,storage).
check_address(L,mem(K),(_,M,_)) :-
    check_tracked(L,K,M,memory).

% check_evm(+L, +K): K is an EVM variable; otherwise stop with an error
check_evm(_L,K) :-
    is_evm(K),
    !.
check_evm(L,K) :-
    location(L,At),
    io:map_error(format('untracked EVM variable ~w~w: add it to evm_globals/1',[K,At])).

% check_effects(+L, +Effects): the EVM variables havocked by a call are tracked
check_effects(L,Effects) :-
    forall(( member(K,Effects), K \== mem, K \== storage ), check_evm(L,K)).

% location(+L, -At): At is the text ' at L', or empty if L is none
location(none,'') :- !.
location(L,At) :-
    format(atom(At),' at ~w',[L]).

% ============================================================================
% HAVOC PREDICATES
% ============================================================================
% Replace parts of an environment Env = (D, M, S) with fresh variables:
% a single entry, an EVM variable, all of memory, or all of storage.
% A fresh variable stands for "any 256-bit word": each predicate
% returns, as its last argument, the constraints 0 =< V < 2^256 for
% every fresh variable it introduces.
% They rely on is_evm/1 and update/4 (defined above).

% word_range(?V, -Cns)
% Cns constrains V to the values of a 256-bit word: 0 =< V < 2^256.
% This is the only place that defines the range of a fresh value.
word_range(V, [V >= 0, V < 115792089237316195423570985008687907853269984665640564039457584007913129639936]). % 2^256

% address_range(?V, -Cns): V is an address
address_range(V, [V >= 0, V < 1461501637330902918203684832716283019655932542976]). % 2^160

% havoc_entry(+Entry, -Entry1, -Cns)
% Entry1 is the entry Entry = (K,V) with the same key K and a fresh
% value, constrained by Cns to the range of a word. This is the only
% place that defines what havocking a single location means.
havoc_entry((K,_), (K,V), Cns) :-
    word_range(V, Cns).

% havoc_evm(+K, +Env0, -Env, -Cns)
% Env is Env0 with the EVM variable K (e.g. gas, balance, returndata)
% bound to a fresh word; everything else is unchanged.
havoc_evm(K, Env0, Env, Cns) :-
    word_range(V, Cns),
    update(Env0, K, V, Env).

% havoc_all(+Components, +Env0, -Env, -Cns)
% Env is Env0 with each listed component havocked. A component is
% mem, storage, or the name of an EVM variable (e.g. gas, balance,
% returndata).
havoc_all([], Env, Env, []).
havoc_all([K|Ks], Env0, Env, Cns) :-
    havoc_comp(K, Env0, Env1, Cns1),
    havoc_all(Ks, Env1, Env, Cns2),
    append(Cns1, Cns2, Cns).

havoc_comp(mem, Env0, Env, Cns) :-
    havoc_mem(Env0, Env, Cns).
havoc_comp(storage, Env0, Env, Cns) :-
    havoc_storage(Env0, Env, Cns).
havoc_comp(K, Env0, Env, Cns) :-
    K \== mem, K \== storage,
    havoc_evm(K, Env0, Env, Cns).

% havoc_mem(+Env0, -Env, -Cns)
% Env is Env0 with every memory location bound to a fresh word.
% The memory keys are kept; globals (storage and EVM variables) and
% the local environment are unchanged.
havoc_mem((D,M,S), (D,M1,S), Cns) :-
    fresh_values(M, M1, Cns).

% havoc_storage(+Env0, -Env, -Cns)
% Env is Env0 with every storage entry bound to a fresh word.
% Storage entries are the non-EVM entries of the globals D: the
% user-defined globals and the off(I) slots. EVM variables, memory and
% the local environment are unchanged.
havoc_storage((D,M,S), (D1,M,S), Cns) :-
    fresh_storage(D, D1, Cns).

% fresh_values(+E, -E1, -Cns): every entry of E havocked
fresh_values([], [], []).
fresh_values([E|Es], [E1|Es1], Cns) :-
    havoc_entry(E, E1, Cns1),
    fresh_values(Es, Es1, Cns2),
    append(Cns1, Cns2, Cns).

% fresh_storage(+D, -D1, -Cns): every entry of D havocked, except the
% EVM variables, which keep their values
fresh_storage([], [], []).
fresh_storage([(K,V)|D], [(K,V)|D1], Cns) :-
    is_evm(K),
    fresh_storage(D, D1, Cns).
fresh_storage([(K,V)|D], [E1|D1], Cns) :-
    \+ is_evm(K),
    havoc_entry((K,V), E1, Cns1),
    fresh_storage(D, D1, Cns2),
    append(Cns1, Cns2, Cns).

% ============================================================================
% TRANSITION RELATION: tr/3
% ============================================================================

% ----------------------------------------------------------------------------
% Abort
tr( cf(cmd(L,_), Env),
    cf(cmd('panic_error_0x01',abort), Env), [] ) :-
        fun('subO_panic_error_0x01',_,_,L). % L is the entry point of 'subO_panic_error_0x01'

% ----------------------------------------------------------------------------
% Unconditional jump
% goto(L1): go to L1
tr(cf(cmd(L,goto(L1)), Env), cf(cmd(L1,C), Env), []) :-
    enabled(L),
    at(L1,C).

% ----------------------------------------------------------------------------
% Conditional jump
% cj(v, L1, L2): go to L1 if v = 0 (false), to L2 if v =\= 0 (true).
% The value of v can be read directly from the frame S.
tr(cf(cmd(L, cj(V0,L1,_L2)), Env), cf(cmd(L1,C), Env), [X0=0|Cns]) :-
    enabled(L),
    eval_arg(V0,Env, X0,Cns), % TODO: v is always local, so a plain lookup would do
    at(L1,C).
tr(cf(cmd(L, cj(V0,_L1,L2)), Env), cf(cmd(L2,C), Env), [X0=\=0|Cns]) :-
    enabled(L),
    eval_arg(V0,Env, X0,Cns),
    at(L2,C).

% ----------------------------------------------------------------------------
% Assignment
% asgn(x, expr(e)): x := e. The value of e is computed by eval/5, which has
% as many clauses as each operation needs (lt, gt, ...), also for operations
% that read the environment (address, gas, balance):
%   eval(L, Op([Args]), (Globals, Memory, Frame), Value, Cns)
% L is the label of the assignment, used by or and by the error messages
tr(cf(cmd(L, asgn(X,expr(E))), Env), cf(cmd(L1,C), Env1), Cns) :-
    enabled(L),
    check_expr(L,E),
    eval(L,E,Env, V,Cns),
    update(Env,X,V,Env1),
    nextlab(L,L1),
    at(L1,C).

% ----------------------------------------------------------------------------
% sstore(p, v): storage[p] := v
% JSON arguments are reversed: sstore([V, P]), so V0 = v, T1 = p
tr(cf(cmd(L, sstore([V0, T1])), (D,M,F)), FinalConfig,Cns) :- % p is a variable: look up its slot
    enabled(L),
    nonvar(T1), T1=var(V1),
    lookup_list(V1,F, K2),
    tr(cf(cmd(L, sstore([V0, K2])), (D,M,F)), FinalConfig,Cns).
tr(cf(cmd(L, sstore([V0, T1])), Env), cf(cmd(L1,C), Env1),Cns) :- % p is a known slot off(K)
    enabled(L),
    nonvar(T1), T1=off(V1),
    check_address(L,off(V1),Env),
    eval_arg(V0,Env, X0,Cns),
    update(Env,off(V1),X0, Env1),
    nextlab(L,L1),
    at(L1,C).
tr(cf(cmd(L, sstore([V0, T1])), Env), cf(cmd(L1,C), Env1),[T1=K|Cns]) :- % p is unbound: any integer slot K
    enabled(L),
    var(T1),
    eval_arg(V0,Env, X0,Cns),
    update_off(Env,K,X0, Env1), % p = K is a constraint: the local p stays unbound
    nextlab(L,L1),
    at(L1,C).

% ----------------------------------------------------------------------------
% mstore(p, v): mem[p..(p+32)) := v
% JSON arguments are reversed: mstore([V, P]), so V0 = v, V1 = p
tr(cf(cmd(L, mstore([V0,var(V1)])), (D,M,F)), FinalConfig,Cns) :- % p is a variable: look up its key
    enabled(L),
    lookup_list(V1,F, K2),
    tr(cf(cmd(L, mstore([V0, mem(K2)])), (D,M,F)), FinalConfig,Cns).
tr(cf(cmd(L, mstore([V0,mem(V1)])), Env), cf(cmd(L1,C), Env2), Cns) :- % p is a known key mem(K)
    enabled(L),
    nonvar(V1),
    check_address(L,mem(V1),Env),
    eval_arg(V0,Env, X0,Cns),
    update(Env, mem(V1), X0, Env2),
    nextlab(L, L1),
    at(L1,C).
tr(cf(cmd(L, mstore([V0,mem(V1)])), Env), cf(cmd(L1,C), Env2), [V1=K|Cns]) :- % p is unbound: any key K
    enabled(L),
    var(V1),
    eval_arg(V0,Env, X0,Cns),
    Env = (_,M,_),
    member((K,_),M),
    update(Env, mem(K), X0, Env2), % p = K is a constraint, as for sstore
    nextlab(L, L1),
    at(L1,C).

% ----------------------------------------------------------------------------
% Group 3: statements that write memory, Op(Args) with Op one of the
% operations listed by mem_op/1.
% The step havocs all of memory (a fresh word for every cell) and moves
% to the next label; storage, the EVM variables and the frame are
% unchanged. The only constraints are the ranges of the fresh words.
% The arguments are not evaluated.
% Havocking all of memory is sound but coarse: a later refinement may
% havoc only the cells actually written.
tr(cf(cmd(L, Cmd), Env0), cf(cmd(L1, C), Env), Cns) :-
    mem_op(Op),
    functor(Cmd, Op, 1),
    enabled(L),
    havoc_mem(Env0, Env, Cns),
    nextlab(L, L1),
    at(L1, C).

% mem_op(?Op): Op is a statement that writes memory
mem_op(mstore8).          % mstore8(p, v):            mem[p] := v & 0xff
mem_op(mcopy).            % mcopy(t, f, s):           mem[f..f+s) to mem[t..)
mem_op(calldatacopy).     % calldatacopy(t, f, s):    calldata to mem[t..)
mem_op(codecopy).         % codecopy(t, f, s):        code to mem[t..)
mem_op(extcodecopy).      % extcodecopy(a, t, f, s):  code at address a to mem[t..)
mem_op(returndatacopy).   % returndatacopy(t, f, s):  return data to mem[t..)
mem_op(datacopy).         % datacopy(t, f, s):        like codecopy
mem_op(setimmutable).     % setimmutable(off, "name", v): writes into memory

% ----------------------------------------------------------------------------
% End of the transaction: return, stop, selfdestruct, revert, invalid
% These statements have no tr/3 rule, on purpose: the analysis is about a
% single transaction and the reachability of panic_error_0x01, and nothing
% is executed after them, so the path stops there.

% end_op(?Op): Op is a statement that ends the transaction
end_op(return).
end_op(stop).
end_op(selfdestruct).
end_op(revert).
end_op(invalid).

% ----------------------------------------------------------------------------
% Unsupported statement: stop the specialization with an error
tr(cf(cmd(L, Cmd), _Env), _Cf, []) :-
    nonvar(Cmd),
    enabled(L),
    functor(Cmd, Op, _),
    \+ supported_op(Op),
    io:map_error(format('unsupported command ~w at ~w',[Op,L])).

% supported_op(?Op): Op is a statement with a tr/3 rule, or without one on
% purpose (abort, ret and the statements that end the transaction)
supported_op(abort).
supported_op(ret).
supported_op(fun_call).
supported_op(goto).
supported_op(cj).
supported_op(asgn).
supported_op(sstore).
supported_op(mstore).
supported_op(Op) :- end_op(Op).
supported_op(Op) :- mem_op(Op).
supported_op(Op) :- skip_op(Op).
supported_op(Op) :- create_op(Op).
supported_op(Op) :- call_effects(Op,_,_).
supported_op(Op) :- log_topics(Op,_).

% ----------------------------------------------------------------------------
% Function call
r_clause(
    tr(cf(cmd(L, fun_call(F, InputList, OutputList)), Env), Cf3,Cs2), [
        enabled(L),
        call( ( write(' *** fun_call: '), write(F), nl, nl ) ),
        map_log(finest,( write(' *** fun_call: '), write(F), nl, nl) ),
        % fun_call_prologue also prepares the final callee environment
        fun_call_prologue(F,InputList,Env, Cf1,Cf2,_Cs1),
        reachable(Cf1, Cf2),
        fun_call_epilogue(F,L,OutputList,Cf2,Env, Cf3,Cs2)
        ]
).

% Function call prologue
fun_call_prologue(F,InputList,Env, cf(cmd(FL,C),Env1),Cf2,Cns) :-
    check_supported(F),
    % evaluate the function inputs
    eval_list(InputList,Env,[], Vs,Cs1),
    % build the frame for parameters and local variables
    build_funenv_invert(F,Vs, Frame,Cs2), append(Cs1,Cs2,Cns),
    Env = (D,M,_S), Env1 = (D,M,Frame),
    % function entry point
    firstlab(F, FL), at(FL, C),
    % final callee environment (a copy of the initial env)
    copy_term((D,M,Frame),(CpyD,CpyM,CpyFrame)),
    Env2 = (CpyD,CpyM,CpyFrame),
    Cf2 = cf(_Cmd, Env2).

% Function call epilogue, one clause for each way the callee ends:
% the callee executes ret (regular return)
fun_call_epilogue(F,L,OutputList,Cf1,Env2, Cf2, Cs) :-
    % retrieve the ret instruction of F
    atom_concat(F,'_ret',LR), at(LR,ret(ReturnVars)),
    Cf1 = cf(cmd(LR, ret(ReturnVars)), Env1),
    % evaluate the returned values
    eval_outputs(ReturnVars,Env1,[], EvaluatedOutputs,Cs1),
    % update the callee environment
    %assign_outputs(OutputList, EvaluatedOutputs, Env2, Env3),  Cs2=[],
    assign_outputs(OutputList, EvaluatedOutputs, Env2, Env3,Cs2),
    append(Cs1,Cs2,Cs),
    % command to execute after the function returns
    nextlab(L, L2),
    at(L2, C2),
    Env1 = (D,M,_),
    Env3 = (_,_,Loc),
    Env4 = (D,M,Loc),
    Cf2 = cf(cmd(L2,C2), Env4).
% the callee reaches panic_error_0x01
fun_call_epilogue(_F,_L,_OutputList,Cf1,Env0, Cf2, []) :-
    Cf1 = cf(cmd(panic_error_0x01, abort), Env1),
    Env0 = (_,_,Rest),
    Env1 = (D,M,_), Env2 = (D,M,Rest),
    Cf2 = cf(cmd(panic_error_0x01, abort), Env2).

% ----------------------------------------------------------------------------
% Function call prologue: auxiliary predicates

% check_supported(+F): stop with an error if F is a helper that computes the
% storage address of a mapping entry, or of the data of a dynamic array, with
% keccak256: mappings and dynamic arrays are not supported yet.
check_supported(F) :-
    hashed_address(F),
    !,
    io:map_error(format('unsupported: mapping or dynamic array (~w)',[F])).
check_supported(_F).

% hashed_address(+F): F is a storage address helper generated by solc that
% uses keccak256 (the helper of a fixed-size array does not use it)
hashed_address(F) :-
    ( sub_atom(F,_,_,_,mapping_index_access_)
    ; sub_atom(F,_,_,_,array_dataslot_)
    ),
    atom_concat(F,'_Block',Prefix),
    ( at(L,asgn(_,expr(keccak256(_))))
    ; at(L,keccak256(_)) % written without its output by the translator
    ),
    atom_concat(Prefix,_,L),
    !.

eval_list([],_Env,Cs, [],Cs).
eval_list([off(K)|Es],Env,CsI, [off(K)|Vs],CsO):-
    eval_list(Es,Env,CsI, Vs,CsO).
eval_list([E|Es],Env,CsI, [V|Vs],CsO):-
    E \= off(_),
    eval_arg(E, Env, V,C),
    append(CsI,C,CsI1), % TODO: add accumulator
    eval_list(Es,Env,CsI1, Vs,CsO).

pair_params_values([], [], []).
pair_params_values([var(K)|Ps], [V|Vs], [(K, V)|Rest]) :-
    pair_params_values(Ps, Vs, Rest).

build_params_frame_invert(Params, Vs, Frame) :-
    reverse_list(Params, ParamsInv),
    pair_params_values(ParamsInv, Vs, Frame).

build_funenv_invert(F,Vs, Frame,Cns) :-
    fun(F, Params, Locals, _Entry),
    build_params_frame_invert(Params, Vs, FrameParams),
    initialize_locals(Locals, FrameLocals,Cns),
    append(FrameParams, FrameLocals, Frame).

initialize_locals([], [],[]).
initialize_locals([var(K)|Ls], [(K,V)|FrameLocals],[V=0|Vs]) :-
    initialize_locals(Ls, FrameLocals,Vs).

% firstlab(+F, -FL): FL is the entry point of F
firstlab(F, FL) :-
    fun(F, _Params, _Locals, FL).

% ----------------------------------------------------------------------------
% Function call epilogue: auxiliary predicates
eval_outputs([],_Env,Cs, [],Cs).
eval_outputs([V|Vs],Env,CsI, [Val|Vals],CsO) :-
    eval_arg(V,Env,Val, C),
    append(CsI,C,CsI1),
    eval_outputs(Vs,Env,CsI1, Vals,CsO).

% assign_outputs(+Vars, +Vals, +Env0, -Env)
% NOTE: unused (referenced only in a commented-out line of fun_call_epilogue/7)
assign_outputs([], [], Env, Env).
assign_outputs([var(Key)|RestVars],[Val|RestVals],Env, Env2) :-
    update(Env,var(Key),Val,Env1),
    assign_outputs(RestVars,RestVals,Env1, Env2).

% assign_outputs(+Vars, +Vals, +Env0, -Env, -Cns): each output variable of
% Vars gets a fresh value, equal to its result in Vals
assign_outputs([], [], Env, Env,[]).
assign_outputs([var(Key)|RestVars],[Val|RestVals],Env, Env2,[Var=Val|Cs]) :-
    update(Env,var(Key),Var,Env1),
    assign_outputs(RestVars,RestVals,Env1, Env2,Cs).

% reverse_list(+L, -R): R is the list L reversed
reverse_list(List, Reversed) :-
    reverse_list_acc(List, [], Reversed).

% reverse_list_acc(+L, +Acc, -R): auxiliary predicate of reverse_list/2
reverse_list_acc([], Acc, Acc).
reverse_list_acc([Head|Tail], Acc, Reversed) :-
    reverse_list_acc(Tail, [Head|Acc], Reversed).

% ----------------------------------------------------------------------------
% Group 1: statements treated as a skip, Op(Args) with Op one of
% pop, tstore.
% The step leaves the environment unchanged, adds no constraints and
% moves to the next label; the arguments are not evaluated.
%   - pop(x) discards a value;
%   - tstore(p, v) writes transient storage, which the environment
%     does not model. Skipping it is sound only as long as tload
%     returns a fresh value (group 5).
% skip_op/1 is called before functor/3, so the rule also works when
% the command is unbound.
tr(cf(cmd(L, Cmd), Env), cf(cmd(L1, C), Env), []) :-
    skip_op(Op),
    functor(Cmd, Op, 1),
    enabled(L),
    nextlab(L, L1),
    at(L1, C).

% skip_op(?Op): Op is a statement treated as a skip
skip_op(pop).
skip_op(tstore).

% ----------------------------------------------------------------------------
% Group 4: contract creation, Op(Args, R) with Op one of create,
% create2; same structure as call(Args, R0): Args in evaluation
% (reversed) order, R receives the new address.
%   create(v, p, n)      as create([N, P, V], R)
%   create2(v, p, n, s)  as create2([S, N, P, V], R)
% The constructor of the new contract is not executed and the
% arguments are not evaluated. The two outcomes are produced
% nondeterministically:
%   - failure: R = 0; the constructor's changes are undone, so only
%     returndata and gas are havocked;
%   - success: R is a nonzero 160-bit address; storage and balance
%     (v wei sent, possible reentrancy) are havocked too.
% Memory is not changed: the code is only read from it.
tr(cf(cmd(L, Cmd), Env0), cf(cmd(L1, C), Env2), Cns) :-
    create_op(Op),
    functor(Cmd, Op, 2),
    arg(2, Cmd, R),
    enabled(L),
    (   ACns = [A = 0],
        Effects = [returndata, gas]
    ;   ACns = [A > 0, A < 1461501637330902918203684832716283019655932542976], % 2^160
        Effects = [storage, balance, returndata, gas]
    ),
    check_effects(L, Effects),
    havoc_all(Effects, Env0, Env1, HCns),
    append(ACns, HCns, Cns),
    update(Env1, R, A, Env2),
    nextlab(L, L1),
    at(L1, C).

% create_op(?Op): Op creates a contract
create_op(create).
create_op(create2).

% ----------------------------------------------------------------------------
% Events: log0, ..., log4
%
% logN(p, s, t1, ..., tN) emits an event with N topics (t1, ..., tN)
% and data mem[p .. p+s). The arguments arrive already evaluated, in
% evaluation order (right to left), e.g. log1(p, s, t1) as [T1, S0, P0].
%
% ASSUMPTION: for now we use a side-effect-free semantics for logs.
% A log step leaves the environment unchanged and emits nothing, so
% control just moves to the next label.
% This deliberately ignores three effects of the EVM semantics:
%   - the log entry (topics + data) is not recorded;
%   - reading mem[p .. p+s) does not expand memory, so msize() and
%     gas do not change;
%   - a log inside a static call context does not revert.
% Future versions may model some of these.
tr(cf(cmd(L, Log), Env), cf(cmd(L1, C), Env), []) :-
    log_op(Log),
    enabled(L),
    nextlab(L, L1), at(L1, C).

% log_op(+Log): Log is logN applied to a list of N topics plus p and s
log_op(Log) :-
    Log =.. [Op, Args],
    log_topics(Op, N),
    length(Args, Len),
    Len =:= N + 2.

% log_topics(?Op, ?N): opcode Op takes N topics
log_topics(log0, 0).
log_topics(log1, 1).
log_topics(log2, 2).
log_topics(log3, 3).
log_topics(log4, 4).

% ----------------------------------------------------------------------------
% Group 2: calls to foreign code, Op(Args, R) with Op one of call, callcode,
% delegatecall, staticcall. Args are in evaluation (reversed) order,
% R receives the success flag:
%   call([OutSize, Out, InSize, In, V, A, G], R)
%   callcode([OutSize, Out, InSize, In, V, A, G], R)
%   delegatecall([OutSize, Out, InSize, In, A, G], R)
%   staticcall([OutSize, Out, InSize, In, A, G], R)
% The callee is not executed: the step havocs the components the call
% may change, as listed by call_effects/3, and assigns the flag to R.
% The two outcomes are produced nondeterministically; a call may fail
% in any state (e.g. the callee reverts or runs out of gas):
%   - success (flag 1): the OnSuccess components are havocked; for
%     calls that transfer value, the value is at most the balance;
%   - failure (flag 0): the callee's state changes are undone, so
%     only the OnFailure components are havocked.
% The semantics is sound w.r.t. reentrancy: on success the callee may
% have called back into this contract, so storage and balance are
% havocked, not computed.
% Refinements (all sound):
%   - memory is written only in mem[Out .. Out+OutSize): if OutSize is
%     0, memory is unchanged (this keeps the free-memory pointer);
%     otherwise all of memory is havocked. A literal OutSize, num(K),
%     is decided directly, without a case split;
%   - gas never increases: the new gas is at most the old one.
% Only OutSize and (for call, callcode) the value V are evaluated.
tr(cf(cmd(L, Cmd), Env0), cf(cmd(L1, C), Env2), Cns) :-
    call_effects(Op, OnSuccess, OnFailure),
    functor(Cmd, Op, 2),
    arg(1, Cmd, Args),
    arg(2, Cmd, R),
    enabled(L),
    % outcome
    (   F = 1, Effects0 = OnSuccess,
        call_success_cns(L, Op, Args, Env0, SCns)
    ;   F = 0, Effects0 = OnFailure,
        SCns = []
    ),
    % memory: unchanged iff OutSize is 0 (decided here if it is a literal)
    Args = [OutSize|_],
    (   nonvar(OutSize), OutSize = num(K), integer(K)
    ->  MCns = [], OSCns = [],
        ( K =:= 0 -> delete(Effects0, mem, Effects) ; Effects = Effects0 )
    ;   eval_arg(OutSize, Env0, OS, OSCns),
        (   MCns = [OS = 0],   delete(Effects0, mem, Effects)
        ;   MCns = [OS =\= 0], Effects = Effects0
        )
    ),
    % havoc, gas never increases
    check_effects(L, Effects),
    lookup_evm(L,gas, Env0, Gas0),
    havoc_all(Effects, Env0, Env1, HCns),
    lookup_evm(L,gas, Env1, Gas1),
    update(Env1, R, Flag, Env2),
    append([[Flag = F, Gas1 =< Gas0], SCns, OSCns, MCns, HCns], Cns),
    nextlab(L, L1),
    at(L1, C).

% call_effects(?Op, ?OnSuccess, ?OnFailure)
% Components havocked by a call when it succeeds and when it fails.
%   - all four write their output to mem[out..out+outsize) and set
%     the return data, also on failure (revert data);
%   - call may reenter this contract; callcode and delegatecall run
%     foreign code in the caller's context: in all three cases the
%     caller's storage and balance may change;
%   - staticcall cannot change any state.
call_effects(call,
             [mem, storage, balance, returndata, gas],
             [mem, returndata, gas]).
call_effects(callcode,
             [mem, storage, balance, returndata, gas],
             [mem, returndata, gas]).
call_effects(delegatecall,
             [mem, storage, balance, returndata, gas],
             [mem, returndata, gas]).
call_effects(staticcall,
             [mem, returndata, gas],
             [mem, returndata, gas]).

% call_success_cns(+L, +Op, +Args, +Env, -Cns)
% Cns holds when a call Op(Args, _) can succeed in Env: a call that
% transfers value V (call, callcode) needs V =< balance; the others
% have no extra condition.
call_success_cns(L, Op, Args, Env, [W =< B|WCns]) :-
    value_call(Op),
    nth0(4, Args, V),
    eval_arg(V, Env, W, WCns),
    lookup_evm(L,balance, Env, B).
call_success_cns(_L, Op, _Args, _Env, []) :-
    \+ value_call(Op).

% value_call(?Op): Op transfers value (5th element of Args)
value_call(call).
value_call(callcode).

% ============================================================================
% ARGUMENT EVALUATION: eval_arg/4
% ============================================================================
% logic variable
eval_arg(X,_Env, X,[]) :-
    var(X).
% number
eval_arg(A,_Env, V,[V=X]) :-
    nonvar(A),
    A = num(X).
% plain number: a local that holds a constant computed by not(num(C))
eval_arg(A,_Env, V,[V=A]) :-
    number(A).
% offset
eval_arg(A,(D,_,_), V,[V=X]) :-
    nonvar(A),
    A = off(K),
    nonvar(K),
    !,
    check_tracked(none,K,D,storage),
    lookup_list(K,D,X).
eval_arg(A,(D,_,_), V,[K=I,V=X]) :-
    nonvar(A),
    A = off(K),
    var(K),
    member((I,X),D), integer(I).
% var
eval_arg(A,(D,M,F), V,C) :-
    nonvar(A),
    A = var(K),
    lookup_list(K,F, T),
    eval_arg(T,(D,M,F), V,C).
% mem
eval_arg(A,(_,M,_), V,[V=X]) :-
    nonvar(A),
    A = mem(K),
    nonvar(K),
    check_tracked(none,K,M,memory),
    lookup_list(K,M,X).
eval_arg(A,(_,M,_), V,[K=I,V=X]) :-
    nonvar(A),
    A = mem(K),
    var(K),
    member((I,X),M).

% ============================================================================
% EXPRESSION EVALUATION: eval/5
% ============================================================================

% ----------------------------------------------------------------------------
% Comparison and arithmetic
%% iszero(x): 1 if x == 0, 0 otherwise
eval(_L, iszero([V0]),Env, V1,[X0=0,V1=1|Cns]) :-
    eval_arg(V0,Env, X0,Cns).
eval(_L, iszero([V0]),Env, V1,[X0=\=0,V1=0|Cns]) :-
    eval_arg(V0,Env, X0,Cns).

%% eq(x, y): 1 if x == y, 0 otherwise
% JSON arguments are reversed: eq([Y, X]), so V0 = y, V1 = x
eval(_L, eq([V0,V1]),Env, V2,[X0=Y0,V2=1|Cns]) :-
    eval_arg(V0,Env, Y0,C1),
    eval_arg(V1,Env, X0,C2),
    append(C1,C2,Cns).
eval(_L, eq([V0,V1]),Env, V2,[X0=\=Y0,V2=0|Cns]) :-
    eval_arg(V0,Env, Y0,C1),
    eval_arg(V1,Env, X0,C2),
    append(C1,C2,Cns).

%% lt(x, y): 1 if x < y, 0 otherwise
% JSON arguments are reversed: lt([Y, X]), so V0 = y, V1 = x
eval(_L, lt([V0,V1]),Env, V2,[X0<Y0, V2=1|Cns]) :-
    eval_arg(V0,Env, Y0,C1),
    eval_arg(V1,Env, X0,C2),
    append(C1,C2,Cns).
eval(_L, lt([V0,V1]),Env, V2,[X0>=Y0, V2=0|Cns]) :-
    eval_arg(V0,Env, Y0,C1),
    eval_arg(V1,Env, X0,C2),
    append(C1,C2,Cns).

%% gt(x, y): 1 if x > y, 0 otherwise
% JSON arguments are reversed: gt([Y, X]), so V0 = y, V1 = x
eval(_L, gt([V0,V1]),Env, V2,[X0>Y0, V2=1|Cns]) :-
    eval_arg(V0,Env, Y0,C1),
    eval_arg(V1,Env, X0,C2),
    append(C1,C2,Cns).
eval(_L, gt([V0,V1]),Env, V2,[X0=<Y0, V2=0|Cns]) :-
    eval_arg(V0,Env, Y0,C1),
    eval_arg(V1,Env, X0,C2),
    append(C1,C2,Cns).

%% slt(x, y): 1 if x < y, 0 otherwise, for signed numbers in two's complement
% JSON arguments are reversed: slt([Y, X]), so V0 = y, V1 = x
eval(_L, slt([V0,V1]),Env, V2,Cns) :-
    eval_arg(V0,Env, Y0,C1),
    eval_arg(V1,Env, X0,C2),
    signed_lt(X0,Y0, V2,C3),
    append([C3,C1,C2],Cns).

%% sgt(x, y): 1 if x > y, 0 otherwise, for signed numbers: slt(y, x)
% JSON arguments are reversed: sgt([Y, X]), so V0 = y, V1 = x
eval(L, sgt([V0,V1]),Env, V2,Cns) :-
    eval(L, slt([V1,V0]),Env, V2,Cns).

% signed_lt(?X, ?Y, ?V, -Cns): V is 1 if the word X is less than the word Y as
% a signed number, 0 otherwise. A word is negative iff it is >= 2^255; two
% words with the same sign are in the same order as the unsigned ones.
signed_lt(X,Y, V,[X>=H, Y<H,  V=1]) :- min_negative(H).  % x < 0 =< y
signed_lt(X,Y, V,[X<Y,  Y<H,  V=1]) :- min_negative(H).  % 0 =< x < y
signed_lt(X,Y, V,[X<Y,  X>=H, V=1]) :- min_negative(H).  % x < y < 0
signed_lt(X,Y, V,[X<H,  Y>=H, V=0]) :- min_negative(H).  % y < 0 =< x
signed_lt(X,Y, V,[X>=Y, X<H,  V=0]) :- min_negative(H).  % 0 =< y =< x
signed_lt(X,Y, V,[X>=Y, Y>=H, V=0]) :- min_negative(H).  % y =< x < 0

% min_negative(-H): the smallest word that is negative as a signed number
min_negative(57896044618658097711785492504343953926634992332820282019728792003956564819968). % 2^255

%% add(x, y): (x + y) mod 2^256
% JSON arguments are reversed: add([Y, X]), so V0 = y, V1 = x
eval(_L, add([V0,V1]),Env, V2,[X0+Y0<W, V2=X0+Y0|Cns]) :-      % no overflow
    word_size(W),
    eval_arg(V0,Env, Y0,C1),
    eval_arg(V1,Env, X0,C2),
    append(C1,C2,Cns).
eval(_L, add([V0,V1]),Env, V2,[X0+Y0>=W, V2=X0+Y0-W|Cns]) :-   % overflow
    word_size(W),
    eval_arg(V0,Env, Y0,C1),
    eval_arg(V1,Env, X0,C2),
    append(C1,C2,Cns).

%% sub(x, y): (x - y) mod 2^256
% JSON arguments are reversed: sub([Y, X]), so V0 = y, V1 = x
eval(_L, sub([V0,V1]),Env, V2,[X0>=Y0, V2=X0-Y0|Cns]) :-       % no underflow
    eval_arg(V0,Env, Y0,C1),
    eval_arg(V1,Env, X0,C2),
    append(C1,C2,Cns).
eval(_L, sub([V0,V1]),Env, V2,[X0<Y0, V2=X0-Y0+W|Cns]) :-      % underflow
    word_size(W),
    eval_arg(V0,Env, Y0,C1),
    eval_arg(V1,Env, X0,C2),
    append(C1,C2,Cns).

% word_size(-W): the number of words
word_size(115792089237316195423570985008687907853269984665640564039457584007913129639936). % 2^256

%% mul(x, y): (x * y) mod 2^256
% JSON arguments are reversed: mul([Y, X]), so V0 = y, V1 = x
% The constraints stay linear (LIA): X0*Y0 is never emitted.
% Literal operand num(C): C is known in Prolog, so C*X is linear. The result
% is exact if there is no overflow (also when X = 0 or C = 0).
eval(_L, mul([num(C),V1]), Env, V2,Cns) :-
    integer(C),
    eval_arg(V1,Env, X0,C1),
    mul_literal(C,X0, V2,C2),
    append(C2,C1,Cns).
eval(_L, mul([V0,num(C)]), Env, V2,Cns) :-
    integer(C), \+ literal(V0),
    eval_arg(V0,Env, Y0,C1),
    mul_literal(C,Y0, V2,C2),
    append(C2,C1,Cns).
% Both operands symbolic: exact zero cases, otherwise V2 is havocked.
eval(_L, mul([V0,V1]), Env, V2,[Y0=0, V2=0|Cns]) :-
    \+ literal(V0), \+ literal(V1),
    eval_arg(V0,Env, Y0,Cns).
eval(_L, mul([V0,V1]), Env, V2,[Y0=\=0, X0=0, V2=0|Cns]) :-
    \+ literal(V0), \+ literal(V1),
    eval_arg(V0,Env, Y0,C1),
    eval_arg(V1,Env, X0,C2),
    append(C1,C2,Cns).
% NOTE: V2 is havocked; the model does not track the product of two variables.
% Only the word range: with wraparound the product can be smaller than
% either operand (e.g. 2^255 * 2 = 0), so V2 >= X0 would not be sound.
eval(_L, mul([V0,V1]), Env, V2,[Y0=\=0, X0=\=0|Cns]) :-
    \+ literal(V0), \+ literal(V1),
    eval_arg(V0,Env, Y0,C1),
    eval_arg(V1,Env, X0,C2),
    word_range(V2, RCns),
    append([C1,C2,RCns],Cns).

% mul_literal(+C, ?X, ?V, -Cns): V = (C * X) mod 2^256, C an integer
mul_literal(C,X, V,[C*X<W, V=C*X]) :-      % no overflow
    word_size(W).
mul_literal(C,X, V,[C*X>=W|RCns]) :-       % overflow
    % NOTE: V is havocked
    word_size(W),
    word_range(V, RCns).

% literal(+Arg): Arg is an integer literal num(C)
literal(num(C)) :- integer(C).

%% div(x, y): x / y, or 0 if y == 0
% JSON arguments are reversed: div([Y, X]), so V0 = y, V1 = x
eval(_L, div([V0,_V1]),Env, V2,[Y0=0, V2=0|Cns]) :-
    eval_arg(V0,Env, Y0,Cns).
eval(_L, div([V0,V1]),Env, V2,[Y0=\=0, X0=0, V2=0|Cns]) :-
    eval_arg(V0,Env, Y0,C1),
    eval_arg(V1,Env, X0,C2),
    append(C1,C2,Cns).
% NOTE: V2 is havocked; the model does not track div results.
% Sound bound: since y >= 1, x / y =< x.
eval(_L, div([V0,V1]),Env, V2,[Y0=\=0, X0=\=0, V2=<X0|Cns]) :-
    eval_arg(V0,Env, Y0,C1),
    eval_arg(V1,Env, X0,C2),
    word_range(V2, RCns),
    append([C1,C2,RCns],Cns).

%% sdiv(x, y): x / y for signed numbers in two's complement, or 0 if y == 0
% JSON arguments are reversed: sdiv([Y, X]), so V0 = y, V1 = x
eval(_L, sdiv([V0,_V1]),Env, V2,[Y0=0, V2=0|Cns]) :-
    eval_arg(V0,Env, Y0,Cns).
eval(_L, sdiv([V0,V1]),Env, V2,[Y0=\=0, X0=0, V2=0|Cns]) :-
    eval_arg(V0,Env, Y0,C1),
    eval_arg(V1,Env, X0,C2),
    append(C1,C2,Cns).
% NOTE: V2 is havocked; the model does not track sdiv results.
% Only the word range: a signed result can be any word.
eval(_L, sdiv([V0, V1]),Env, V2,[Y0=\=0, X0=\=0|Cns]) :-
    eval_arg(V0,Env, Y0,C1),
    eval_arg(V1,Env, X0,C2),
    word_range(V2, RCns),
    append([C1,C2,RCns],Cns).

%% mod(x, y): x % y, or 0 if y == 0
% JSON arguments are reversed: mod([Y, X]), so V0 = y, V1 = x
eval(_L, mod([V0,_V1]), Env, V2,[Y0=0, V2=0|Cns]) :-
    eval_arg(V0,Env, Y0,Cns).
eval(_L, mod([V0,V1]), Env, V2,[Y0=\=0, X0=0, V2=0|Cns]) :-
    eval_arg(V0,Env, Y0,C1),
    eval_arg(V1,Env, X0,C2),
    append(C1,C2,Cns).
% NOTE: V2 is havocked; the model does not track mod results.
% Sound bounds: x % y < y and x % y =< x.
eval(_L, mod([V0,V1]), Env, V2,[Y0=\=0, X0=\=0, V2<Y0, V2=<X0|Cns]) :-
    eval_arg(V0,Env, Y0,C1),
    eval_arg(V1,Env, X0,C2),
    word_range(V2, RCns),
    append([C1,C2,RCns],Cns).

%% smod(x, y): x % y for signed numbers in two's complement, or 0 if y == 0
% JSON arguments are reversed: smod([Y, X]), so V0 = y, V1 = x
eval(_L, smod([V0,_V1]), Env, V2,[Y0=0, V2=0|Cns]) :-
    eval_arg(V0,Env, Y0,Cns).
eval(_L, smod([V0, V1]), Env, V2,[Y0=\=0, X0=0, V2=0|Cns]) :-
    eval_arg(V0,Env, Y0,C1),
    eval_arg(V1,Env, X0,C2),
    append(C1,C2,Cns).
% NOTE: V2 is havocked; the model does not track smod results.
% Only the word range: a signed result can be any word.
eval(_L, smod([V0, V1]), Env, V2,[Y0=\=0, X0=\=0|Cns]) :-
    eval_arg(V0,Env, Y0,C1),
    eval_arg(V1,Env, X0,C2),
    word_range(V2, RCns),
    append([C1,C2,RCns],Cns).

% ----------------------------------------------------------------------------
% Supported expressions
% check_expr(+L, +E): stop with an error if the operation of the expression E,
% at label L, is not supported
check_expr(L,E) :-
    functor(E, Op, _),
    (   supported_expr(Op)
    ->  true
    ;   io:map_error(format('unsupported expression ~w at ~w',[Op,L]))
    ).

% supported_expr(?Op): Op is an operation with a rule of eval/5
supported_expr(Op) :- havoc_op(Op).
supported_expr(iszero).
supported_expr(eq).
supported_expr(lt).
supported_expr(gt).
supported_expr(slt).
supported_expr(sgt).
supported_expr(add).
supported_expr(sub).
supported_expr(mul).
supported_expr(div).
supported_expr(sdiv).
supported_expr(mod).
supported_expr(smod).
supported_expr(phiFunction).
supported_expr(and).
supported_expr(or).
supported_expr(not).
supported_expr(shl).
supported_expr(shr).
supported_expr(sar).
supported_expr(gas).
supported_expr(address).
supported_expr(balance).
supported_expr(selfbalance).
supported_expr(caller).
supported_expr(callvalue).
supported_expr(chainid).
supported_expr(basefee).
supported_expr(origin).
supported_expr(gasprice).
supported_expr(coinbase).
supported_expr(timestamp).
supported_expr(number).
supported_expr(prevrandao).
supported_expr(difficulty).
supported_expr(gaslimit).
supported_expr(memoryguard).
supported_expr(mload).
supported_expr(sload).

% ----------------------------------------------------------------------------
% Havocked operations
% eval(L, E, Env, V, Cns) for an operation listed by havoc_op/1, which the
% model does not compute: V is a fresh word (0 =< V < 2^256), possibly
% bounded by havoc_bound/5. The arguments are not evaluated, except
% those havoc_bound/5 needs. Each operation is recognised by its
% functor only, so e.g. both datasize and datasize([...]) match.
eval(_L, E, Env, V, Cns) :-
    havoc_op(Op),
    functor(E, Op, _),
    word_range(V, RCns),
    havoc_bound(Op, E, Env, V, BCns),
    append(BCns, RCns, Cns).

% havoc_op(?Op): Op is an expression whose result is havocked
havoc_op(exp).             % exp(x, y):        x ** y (non-linear)
havoc_op(addmod).          % addmod(x, y, m):  (x + y) % m, bounded
havoc_op(mulmod).          % mulmod(x, y, m):  (x * y) % m, bounded
havoc_op(xor).             % xor(x, y):        bitwise xor
havoc_op(byte).            % byte(n, x):       n-th byte of x, bounded
havoc_op(clz).             % clz(x):           number of leading zero bits, bounded
havoc_op(signextend).      % signextend(i, x): sign extension of x
havoc_op(keccak256).       % keccak256(p, n):  hash of mem[p..p+n)
havoc_op(extcodehash).     % extcodehash(a):   code hash of address a
havoc_op(blockhash).       % blockhash(b):     hash of block b
havoc_op(calldataload).    % calldataload(p):  calldata[p..p+32)
havoc_op(calldatasize).    % calldatasize():   size of the calldata
havoc_op(codesize).        % codesize():       size of the current code
havoc_op(extcodesize).     % extcodesize(a):   size of the code at a
havoc_op(datasize).        % datasize(x):      size of data object x
havoc_op(dataoffset).      % dataoffset(x):    offset of data object x
havoc_op(returndatasize).  % returndatasize(): size of the last returndata
havoc_op(msize).           % msize():          size of the memory
havoc_op(tload).           % tload(p):         transient storage at p
havoc_op(pc).              % pc():             current program counter
havoc_op(blobhash).        % blobhash(i):      versioned hash of blob i
havoc_op(blobbasefee).     % blobbasefee():    blob base fee of the block
havoc_op(loadimmutable).   % loadimmutable(n): value of immutable n
havoc_op(linkersymbol).    % linkersymbol(l):  address of library l, bounded

% havoc_bound(+Op, +E, +Env, ?V, -Cns)
% Cns are extra (sound, linear) constraints on the havocked result V
% of E = Op(Args); the arguments are in evaluation (reversed) order.
%   - addmod(x, y, m), mulmod(x, y, m), as Op([M, Y, X]):
%     V = 0 if m = 0, otherwise V < m;
%   - byte(n, x), as byte([X, N]):
%     V = 0 if n > 31, otherwise V =< 255;
%   - clz(x): V =< 256;
%   - linkersymbol(l): V is an address, V < 2^160;
%   - any other operation: no extra constraint.
havoc_bound(addmod, addmod([M|_]), Env, V, Cns) :-
    mod_bound(M, Env, V, Cns).
havoc_bound(mulmod, mulmod([M|_]), Env, V, Cns) :-
    mod_bound(M, Env, V, Cns).
havoc_bound(byte, byte([_X, N]), Env, V, Cns) :-
    eval_arg(N, Env, N0, NCns),
    (   BCns = [N0 > 31, V = 0]
    ;   BCns = [N0 =< 31, V =< 255]
    ),
    append(NCns, BCns, Cns).
havoc_bound(clz, _E, _Env, V, [V =< 256]).
havoc_bound(linkersymbol, _E, _Env, V, [V < 1461501637330902918203684832716283019655932542976]). % 2^160
havoc_bound(Op, _E, _Env, _V, []) :-
    \+ bounded_op(Op).

% bounded_op(?Op): Op has a clause of havoc_bound/5 of its own
bounded_op(addmod).
bounded_op(mulmod).
bounded_op(byte).
bounded_op(clz).
bounded_op(linkersymbol).

% mod_bound(+M, +Env, ?V, -Cns): V is a result modulo M
mod_bound(M, Env, V, Cns) :-
    eval_arg(M, Env, M0, MCns),
    (   BCns = [M0 = 0, V = 0]
    ;   BCns = [M0 =\= 0, V < M0]
    ),
    append(MCns, BCns, Cns).

% ----------------------------------------------------------------------------
% SSA phi function
%% phiFunction(x): the value of x
eval(_L, phiFunction([V0]),Env, V2,[V1=V2|Cns]) :-
    eval_arg(V0,Env, V1,Cns).

% ----------------------------------------------------------------------------
% Bitwise operations
%% and(x, y): bitwise and of x and y (bit i of the result is 1 iff bit i of
% both operands is 1)
% JSON arguments are reversed: and([Y, X]), so V0 = y, V1 = x
% A constant mask is recognised in either position, as a literal num(C) or
% as a local variable that holds a constant.
eval(_L, and([V0, V1]), Env, V2, Cns) :-            % low mask 2^k-1
    const_operand(V0, V1, Env, M, T),
    low_mask(M),
    !,
    eval_arg(T, Env, X0, C1),
    truncate_mask(X0, M, V2, C2),
    append(C1, C2, Cns).
eval(_L, and([V0, V1]), Env, V2, Cns) :-            % high mask 2^256-2^k
    const_operand(V0, V1, Env, M, T),
    high_mask(M, P),
    !,
    eval_arg(T, Env, X0, C1),
    clear_low_bits(X0, P, V2, C2),
    append(C1, C2, Cns).
eval(_L, and([V0, V1]), Env, V2, [Y0=0, V2=0|Cns]) :-                 % y = 0
    eval_arg(V0, Env, Y0, C0),
    eval_arg(V1, Env, _X0, C1),
    append(C0, C1, Cns).
eval(_L, and([V0, V1]), Env, V2, [Y0=\=0, X0=0, V2=0|Cns]) :-         % x = 0
    eval_arg(V0, Env, Y0, C0),
    eval_arg(V1, Env, X0, C1),
    append(C0, C1, Cns).
% NOTE: V2 is havocked, bounded by both operands (x & y =< x, y).
% The word range is needed while add/sub/mul have no wraparound (an
% operand can exceed 2^256-1); with wraparound it is implied by V2 =< X0.
eval(_L, and([V0, V1]), Env, V2, [Y0=\=0, X0=\=0, V2=<X0, V2=<Y0|Cns]) :-
    eval_arg(V0, Env, Y0, C0),
    eval_arg(V1, Env, X0, C1),
    word_range(V2, RCns),
    append([C0, C1, RCns], Cns).

% truncate_mask(+X, +M, -T, -Cns): T = X /\ M for a low-ones mask M:
% unchanged if X fits in the mask, otherwise some value in [0, M]
truncate_mask(X, M, T, [X=<M, T=X]).
% NOTE: T is havocked
truncate_mask(X, M, T, [X>M, T>=0, T=<M]).

% clear_low_bits(+X, +P, -T, -Cns): T = X with its k lowest bits set to 0,
% where P = 2^k: T is the largest multiple of P not greater than X
clear_low_bits(X, P, T, [X<P, T=0]).
% NOTE: T is havocked
clear_low_bits(X, P, T, [X>=P, T>X-P, T=<X]).

% const_operand(+Arg0, +Arg1, +Env, -C, -Other): one of the two arguments is
% the constant C, Other is the other one
const_operand(V0, V1, Env, C, V1) :-
    const_arg(V0, Env, C).
const_operand(V0, V1, Env, C, V0) :-
    const_arg(V1, Env, C).

% const_arg(+Arg, +Env, -C): Arg is the integer literal C, or a local
% variable that holds the integer C
const_arg(num(C), _Env, C) :-
    integer(C).
const_arg(var(K), (_,_,S), C) :-
    lookup_list(K, S, C),
    integer(C).

% high_mask(+M, -P): M = 2^256 - P with P = 2^k, 1 =< k =< 255, i.e. the k
% lowest bits are all 0 and the others are 1 (e.g. k = 160: the complement
% of the address mask)
high_mask(M, P) :-
    M > 0,
    P is 2^256 - M,
    P > 1, P /\ (P - 1) =:= 0.

% low_mask(+M): M = 2^k - 1, 1 =< k =< 256, i.e. the k lowest bits are all 1
% and the others are 0
% (address mask k = 160, uint8 k = 8, ..., all-ones word k = 256)
low_mask(M) :-
    M > 0,
    M1 is M + 1, M1 /\ M =:= 0,
    M =< 0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff.

%% or(x, y): bitwise or of x and y (bit i of the result is 1 if bit i of at
% least one operand is 1)
% JSON arguments are reversed: or([Y, X]), so V0 = y, V1 = x
% Exact if x and y are masked so that they have no bit in common: solc
% replaces a field of a slot by or(and(slot, not(mask)), and(value, mask))
eval(L, or([V0,V1]),Env, V2,[V2=X0+Y0|Cns]) :-
    masked(L, V0, Env, [], M0),
    masked(L, V1, Env, [], M1),
    M0 /\ M1 =:= 0,
    !,
    eval_arg(V0,Env, Y0,C0),
    eval_arg(V1,Env, X0,C1),
    word_range(V2, RCns),
    append([C0,C1,RCns],Cns).
eval(_L, or([V0,V1]),Env, V2,[Y0=0,   X0=0,   V2=0|Cns]) :-
    eval_arg(V0,Env, Y0,C0),
    eval_arg(V1,Env, X0,C1),
    append(C0,C1,Cns).
eval(_L, or([V0,V1]),Env, V2,[Y0=\=0, X0=0,   V2=Y0|Cns]) :-
    eval_arg(V0,Env, Y0,C0),
    eval_arg(V1,Env, X0,C1),
    append(C0,C1,Cns).
eval(_L, or([V0,V1]),Env, V2,[Y0=0,   X0=\=0, V2=X0|Cns]) :-
    eval_arg(V0,Env, Y0,C0),
    eval_arg(V1,Env, X0,C1),
    append(C0,C1,Cns).
% NOTE: V2 is havocked; or is exact only in the cases above.
% Sound bounds: x | y >= x, x | y >= y and x | y =< x + y.
eval(_L, or([V0,V1]),Env, V2,[Y0=\=0, X0=\=0, V2>=X0, V2>=Y0, V2=<X0+Y0|Cns]) :-
    eval_arg(V0,Env, Y0,C0),
    eval_arg(V1,Env, X0,C1),
    word_range(V2, RCns),
    append([C0,C1,RCns],Cns).

% masked(+L, +Arg, +Env, +Ks, -M): the last assignment to the local variable
% Arg before L, in the same block, is and(x, M) or and(M, x), where M is a
% constant: a literal, or a local that has not been assigned since then. Ks are
% the locals assigned between that assignment and the or. Only assignments are
% crossed: any other command makes masked/5 fail.
% NOTE: blocks must be entered only from their first command.
masked(L, var(K), Env, Ks, M) :-
    nextlab(L0, L),
    at(L0, asgn(var(K0), expr(E))),
    !,
    (   K0 == K
    ->  E = and(Args),
        member(A, Args),
        \+ ( A = var(K1), memberchk(K1, [K|Ks]) ),
        const_arg(A, Env, M),
        !
    ;   masked(L0, var(K), Env, [K0|Ks], M)
    ).

%% not(x): bitwise negation of x (its 256-bit complement)
% The complement of a literal is computed here: V2 is a number, so that and/2
% can recognise it as a mask.
eval(_L, not([num(C)]),_Env, V2,[]) :-
    integer(C),
    !,
    V2 is 2^256 - 1 - C.
eval(_L, not([V0]),Env, V2,[V2 = 115792089237316195423570985008687907853269984665640564039457584007913129639935 - X|Cns]) :-
    eval_arg(V0,Env, X,Cns).

%% shl(x, y): logical shift left of y by x bits
% JSON arguments are reversed: shl([Y, X]), so V0 = y (value), V1 = x (shift)
eval(_L, shl([V0,V1]), Env, V2, [X0=0, V2=Y0|Cns]) :-          % shift 0: identity
    eval_arg(V0, Env, Y0, C0),
    eval_arg(V1, Env, X0, C1),
    append(C0, C1, Cns).
eval(_L, shl([V0,V1]), Env, V2, [X0=\=0, Y0=0, V2=0|Cns]) :-   % value 0: result 0
    eval_arg(V0, Env, Y0, C0),
    eval_arg(V1, Env, X0, C1),
    append(C0, C1, Cns).
% NOTE: V2 is havocked; the model does not track shl results.
% Only the word range: the shifted value wraps around 2^256.
eval(_L, shl([V0,V1]), Env, V2, [X0=\=0, Y0=\=0|Cns]) :-
    eval_arg(V0, Env, Y0, C0),
    eval_arg(V1, Env, X0, C1),
    word_range(V2, RCns),
    append([C0, C1, RCns], Cns).

%% shr(x, y): logical shift right of y by x bits
% JSON arguments are reversed: shr([Y, X]), so V0 = y (value), V1 = x (shift)
eval(_L, shr([V0,V1]), Env, V2, [X0=0, V2=Y0|Cns]) :-          % shift 0: identity
    eval_arg(V0, Env, Y0, C0),
    eval_arg(V1, Env, X0, C1),
    append(C0, C1, Cns).
eval(_L, shr([V0,V1]), Env, V2, [X0=\=0, Y0=0, V2=0|Cns]) :-   % value 0: result 0
    eval_arg(V0, Env, Y0, C0),
    eval_arg(V1, Env, X0, C1),
    append(C0, C1, Cns).
% NOTE: V2 is havocked; the model does not track shr results.
% Sound bounds: y >> x =< y and, for a literal shift x = num(S),
% y >> S < 2^(256-S) (e.g. the selector: y >> 224 < 2^32), or 0 if S >= 256.
eval(_L, shr([V0,V1]), Env, V2, [X0=\=0, Y0=\=0, V2=<Y0|Cns]) :-
    eval_arg(V0, Env, Y0, C0),
    eval_arg(V1, Env, X0, C1),
    word_range(V2, RCns),
    shr_bound(V1, V2, SCns),
    append([C0, C1, RCns, SCns], Cns).

% shr_bound(+Shift, ?V, -Cns): extra bound on V = y >> Shift for a literal Shift
shr_bound(Shift, V, Cns) :-
    (   Shift = num(S), integer(S), S > 0
    ->  ( S >= 256 -> Cns = [V = 0] ; B is 2^(256-S), Cns = [V < B] )
    ;   Cns = []
    ).

%% sar(x, y): signed arithmetic shift right of y by x bits
% JSON arguments are reversed: sar([Y, X]), so V0 = y (value), V1 = x (shift)
eval(_L, sar([V0,V1]), Env, V2, [X0=0, V2=Y0|Cns]) :-          % shift 0: identity
    eval_arg(V0, Env, Y0, C0),
    eval_arg(V1, Env, X0, C1),
    append(C0, C1, Cns).
eval(_L, sar([V0,V1]), Env, V2, [X0=\=0, Y0=0, V2=0|Cns]) :-   % value 0: result 0
    eval_arg(V0, Env, Y0, C0),
    eval_arg(V1, Env, X0, C1),
    append(C0, C1, Cns).
% NOTE: V2 is havocked; the model does not track sar results.
% Only the word range: a negative value is filled with ones.
eval(_L, sar([V0,V1]), Env, V2, [X0=\=0, Y0=\=0|Cns]) :-
    eval_arg(V0, Env, Y0, C0),
    eval_arg(V1, Env, X0, C1),
    word_range(V2, RCns),
    append([C0, C1, RCns], Cns).

% ----------------------------------------------------------------------------
% Environment reads
%% gas(): gas still available
eval(L, gas,Env, V1,[V1=X0]) :-
    lookup_evm(L,'gas',Env, X0).

%% address(): address of the current contract
eval(L, address, Env, V1,[V1=X0]) :-
    lookup_evm(L,'address',Env, X0).

%% balance(a): wei balance at address a
% a is this contract: the EVM variable balance, as for selfbalance()
eval(L, balance([V0]),Env, V1,[A=Self, V1=B|Cns]) :-
    eval_arg(V0,Env, A,Cns),
    lookup_evm(L,'address',Env, Self),
    lookup_evm(L,'balance',Env, B).
% a is another account: its balance is not modelled
% NOTE: V1 is havocked
eval(L, balance([V0]),Env, V1,[A=\=Self|Cns]) :-
    eval_arg(V0,Env, A,C0),
    lookup_evm(L,'address',Env, Self),
    word_range(V1, RCns),
    append(C0,RCns,Cns).

%% selfbalance(): wei balance of the current contract
eval(L, selfbalance,Env, V1,[V1=X0]) :-
    lookup_evm(L,'balance',Env, X0).

%% caller(): call sender
eval(L, caller,Env, V1,[V1=X0]) :-
    lookup_evm(L,'msg.sender',Env, X0).

%% callvalue(): wei sent with the current call
eval(L, callvalue,Env, V1,[V1=X0]):-
    lookup_evm(L,'msg.value',Env, X0).

%% chainid(): ID of the executing chain
eval(L, chainid,Env, V1,[V1=X0]) :-
    lookup_evm(L,'chainid',Env, X0).

%% basefee(): base fee of the current block
eval(L, basefee,Env, V1,[V1=X0]) :-
    lookup_evm(L,'basefee',Env, X0).

%% origin(): transaction sender
eval(L, origin,Env, V1,[V1=X0]) :-
    lookup_evm(L,'tsender',Env, X0).

%% gasprice(): gas price of the transaction
eval(L, gasprice,Env, V1,[V1=X0]) :-
    lookup_evm(L,'gprice',Env, X0).

%% coinbase(): beneficiary of the current block
eval(L, coinbase,Env, V1,[V1=X0]) :-
    lookup_evm(L,'mbeneficiary',Env, X0).

%% timestamp(): timestamp of the current block, in seconds
eval(L, timestamp,Env, V1,[V1=X0]) :-
    lookup_evm(L,'timestamp',Env, X0).

%% number(): number of the current block
eval(L, number,Env, V1,[V1=X0]) :-
    lookup_evm(L,'bnumber',Env, X0).

%% prevrandao(): randomness provided by the beacon chain
eval(L, prevrandao,Env, V1,[V1=X0]) :-
    lookup_evm(L,'prevrandao',Env, X0).

%% difficulty(): old name of prevrandao (the same EVM instruction)
eval(L, difficulty,Env, V1,Cns) :-
    eval(L, prevrandao,Env, V1,Cns).

%% gaslimit(): gas limit of the current block
eval(L, gaslimit,Env, V1,[V1=X0]) :-
    lookup_evm(L,'glimit',Env, X0).

% ----------------------------------------------------------------------------
% Memory and storage
%% memoryguard(size): size; it states that all memory accesses respect
% this bound
% TODO: memoryguard does not change the state, so it is treated as a skip
% for now: the result is always 128.
eval(_L, memoryguard,_Env, V1,[V1=128]).

%% mload(p): mem[p..(p+32)), read from the memory M
eval(L, mload([mem(Key)]),Env, Value,Cns) :-
    check_address(L,mem(Key),Env),
    eval_arg(mem(Key),Env, Value,C1),
    word_range(Value, RCns),
    append(C1,RCns, Cns).
eval(L, mload([var(V0)]),Env, V1,Cns) :- % p is a variable: read the cell it points to
    Env = (_,_,F),
    lookup_list(V0, F, K),
    eval(L, mload([mem(K)]),Env, V1,Cns).

%% sload(p): storage[p]
eval(L, sload([off(Key)]),Env, Value,Cns) :-
    check_address(L,off(Key),Env),
    eval_arg(off(Key),Env, Value,C1),
    word_range(Value, RCns),
    append(C1,RCns, Cns).
eval(L, sload([var(V0)]),Env, V1,Cns) :-
    Env = (_,_,F),
    lookup_list(V0, F, K),
    ( ( nonvar(K), K = off(_) ) ->
        eval(L, sload([K]), Env, V1,Cns)
    ;
        eval(L, sload([off(K)]), Env, V1,Cns)
    ).

