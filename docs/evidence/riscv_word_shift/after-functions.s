"zev-riscv-word-proof.vectorWord":
.Lfunc_begin1775:
	.loc	74 3 0 is_stmt 1
	.cfi_startproc
	addi	sp, sp, -400
	.cfi_def_cfa_offset 400
	sd	ra, 392(sp)
	sd	s0, 384(sp)
	.cfi_offset ra, -8
	.cfi_offset s0, -16
	addi	s0, sp, 400
	.cfi_def_cfa s0, 0
	.cfi_remember_state
	sd	a0, -376(s0)
.Ltmp52131:
	.loc	74 3 38 prologue_end
	sw	a0, -356(s0)
	li	a1, 32
	sd	a1, -384(s0)
	sd	a1, -80(s0)
	addi	a1, s0, -352
	sd	a1, -88(s0)
	li	a1, 0
	sd	a1, -96(s0)
.Ltmp52132:
	.loc	4 5 24
	sw	a0, -72(s0)
	li	a0, 1
	sd	a0, -392(s0)
	sb	a0, -65(s0)
	addi	a0, s0, -96
	.loc	4 53 23
	call	"ops.Of(block.Block(u32,.{ .fixed = 1 })).requireInt"
	ld	a1, -392(s0)
	ld	a2, -384(s0)
	ld	a0, -376(s0)
.Ltmp52133:
	.loc	4 54 34
	sw	a0, -64(s0)
	sb	a1, -57(s0)
	slli	a1, a0, 32
	.loc	4 65 51
	srli	a3, a1, 32
	sd	a3, -56(s0)
	.loc	4 66 40
	sb	a2, -41(s0)
	.loc	4 69 41
	sd	a1, -40(s0)
	.loc	4 70 41
	srliw	a0, a0, 1
	sd	a0, -32(s0)
	sd	a0, -368(s0)
	.loc	4 73 17
	j	.LBB1775_2
.Ltmp52134:
.LBB1775_1:
	.loc	4 0 17 is_stmt 0
	ld	a0, -400(s0)
	.loc	74 5 24 is_stmt 1
	sw	a0, -20(s0)
	.loc	74 5 42 is_stmt 0
	lw	a0, -20(s0)
	.cfi_def_cfa sp, 400
	.loc	74 5 5 epilogue_begin
	ld	ra, 392(sp)
	ld	s0, 384(sp)
	.cfi_restore ra
	.cfi_restore s0
	addi	sp, sp, 400
	.cfi_def_cfa_offset 0
	ret
.LBB1775_2:
	.cfi_restore_state
	.loc	74 0 5
	ld	a0, -368(s0)
	sd	a0, -400(s0)
.Ltmp52135:
	.loc	4 54 13 is_stmt 1
	j	.LBB1775_1
.Ltmp52136:
.Lfunc_end1775:
	.size	"zev-riscv-word-proof.vectorWord", .Lfunc_end1775-"zev-riscv-word-proof.vectorWord"
	.cfi_endproc

"zev-riscv-word-proof.scalarWord":
.Lfunc_begin1774:
	.loc	74 8 0 is_stmt 1
	.cfi_startproc
	addi	sp, sp, -32
	.cfi_def_cfa_offset 32
	sd	ra, 24(sp)
	sd	s0, 16(sp)
	.cfi_offset ra, -8
	.cfi_offset s0, -16
	addi	s0, sp, 32
	.cfi_def_cfa s0, 0
.Ltmp52129:
	.loc	74 8 38 prologue_end
	sw	a0, -20(s0)
	.loc	74 9 18
	srliw	a0, a0, 1
	.cfi_def_cfa sp, 32
	.loc	74 9 5 epilogue_begin is_stmt 0
	ld	ra, 24(sp)
	ld	s0, 16(sp)
	.cfi_restore ra
	.cfi_restore s0
	addi	sp, sp, 32
	.cfi_def_cfa_offset 0
	ret
.Ltmp52130:
.Lfunc_end1774:
	.size	"zev-riscv-word-proof.scalarWord", .Lfunc_end1774-"zev-riscv-word-proof.scalarWord"
	.cfi_endproc

"zev-riscv-word-proof.alignedWord":
.Lfunc_begin1773:
	.loc	74 12 0
	.cfi_startproc
	addi	sp, sp, -336
	.cfi_def_cfa_offset 336
	sd	ra, 328(sp)
	sd	s0, 320(sp)
	.cfi_offset ra, -8
	.cfi_offset s0, -16
	addi	s0, sp, 336
	.cfi_def_cfa s0, 0
.Ltmp52127:
	.loc	74 12 39 prologue_end
	sw	a0, -332(s0)
	li	a1, 32
	sd	a1, -56(s0)
	addi	a1, s0, -328
	sd	a1, -64(s0)
	li	a1, 0
	sd	a1, -72(s0)
	slli	a1, a0, 32
	.loc	74 13 35
	srli	a2, a1, 32
	sd	a2, -48(s0)
	.loc	74 14 26
	sd	a1, -40(s0)
	.loc	74 15 29
	srliw	a0, a0, 1
	sd	a0, -32(s0)
	.loc	74 16 37
	sw	a0, -24(s0)
	sw	a0, -20(s0)
	.loc	74 17 18
	lw	a0, -24(s0)
	.cfi_def_cfa sp, 336
	.loc	74 17 5 epilogue_begin is_stmt 0
	ld	ra, 328(sp)
	ld	s0, 320(sp)
	.cfi_restore ra
	.cfi_restore s0
	addi	sp, sp, 336
	.cfi_def_cfa_offset 0
	ret
.Ltmp52128:
.Lfunc_end1773:
	.size	"zev-riscv-word-proof.alignedWord", .Lfunc_end1773-"zev-riscv-word-proof.alignedWord"
	.cfi_endproc

"zev-riscv-word-proof.signedWord":
.Lfunc_begin1771:
	.loc	74 20 0
	.cfi_startproc
	addi	sp, sp, -400
	.cfi_def_cfa_offset 400
	sd	ra, 392(sp)
	sd	s0, 384(sp)
	.cfi_offset ra, -8
	.cfi_offset s0, -16
	addi	s0, sp, 400
	.cfi_def_cfa s0, 0
	.cfi_remember_state
	sd	a0, -376(s0)
.Ltmp52119:
	.loc	74 20 38 prologue_end
	sw	a0, -356(s0)
	li	a1, 32
	sd	a1, -384(s0)
	sd	a1, -80(s0)
	addi	a1, s0, -352
	sd	a1, -88(s0)
	li	a1, 0
	sd	a1, -96(s0)
.Ltmp52120:
	.loc	4 22 24
	sw	a0, -72(s0)
	li	a0, 1
	sd	a0, -392(s0)
	sb	a0, -65(s0)
	addi	a0, s0, -96
	.loc	4 53 23
	call	"ops.Of(block.Block(i32,.{ .fixed = 1 })).requireInt"
	ld	a2, -392(s0)
	ld	a1, -384(s0)
	ld	a0, -376(s0)
.Ltmp52121:
	.loc	4 54 34
	sw	a0, -64(s0)
	sb	a2, -57(s0)
	.loc	4 65 51
	sd	a0, -56(s0)
	.loc	4 66 40
	sb	a1, -41(s0)
	.loc	4 69 41
	slli	a1, a0, 32
	sd	a1, -40(s0)
	.loc	4 70 41
	sraiw	a0, a0, 1
	sd	a0, -32(s0)
	sd	a0, -368(s0)
	.loc	4 73 17
	j	.LBB1771_2
.Ltmp52122:
.LBB1771_1:
	.loc	4 0 17 is_stmt 0
	ld	a0, -400(s0)
	.loc	74 22 24 is_stmt 1
	sw	a0, -20(s0)
	.loc	74 22 42 is_stmt 0
	lw	a0, -20(s0)
	.cfi_def_cfa sp, 400
	.loc	74 22 5 epilogue_begin
	ld	ra, 392(sp)
	ld	s0, 384(sp)
	.cfi_restore ra
	.cfi_restore s0
	addi	sp, sp, 400
	.cfi_def_cfa_offset 0
	ret
.LBB1771_2:
	.cfi_restore_state
	.loc	74 0 5
	ld	a0, -368(s0)
	sd	a0, -400(s0)
.Ltmp52123:
	.loc	4 54 13 is_stmt 1
	j	.LBB1771_1
.Ltmp52124:
.Lfunc_end1771:
	.size	"zev-riscv-word-proof.signedWord", .Lfunc_end1771-"zev-riscv-word-proof.signedWord"
	.cfi_endproc

"zev-riscv-word-proof.wordFloor":
.Lfunc_begin1661:
	.loc	74 25 0 is_stmt 1
	.cfi_startproc
	addi	sp, sp, -448
	.cfi_def_cfa_offset 448
	sd	ra, 440(sp)
	sd	s0, 432(sp)
	.cfi_offset ra, -8
	.cfi_offset s0, -16
	addi	s0, sp, 448
	.cfi_def_cfa s0, 0
	.cfi_remember_state
	sd	a1, -432(s0)
	sd	a0, -424(s0)
.Ltmp49684:
	.loc	74 25 41 prologue_end
	sw	a0, -368(s0)
	sw	a1, -364(s0)
	li	a2, 32
	sd	a2, -392(s0)
	sd	a2, -88(s0)
	addi	a2, s0, -360
	sd	a2, -96(s0)
	li	a2, 0
	sd	a2, -104(s0)
.Ltmp49685:
	.file	84 "/Users/bytedance/project-z/zev/src/ops" "integer.zig"
	.loc	84 27 26
	sw	a0, -80(s0)
	sw	a1, -76(s0)
	addi	a0, s0, -104
	sd	a0, -416(s0)
	.loc	84 26 23
	call	"ops.integer.Of(block.Block(u32,.{ .fixed = 1 })).requireInt"
	ld	a2, -432(s0)
	ld	a1, -424(s0)
	ld	a0, -416(s0)
	.loc	84 29 13
	and	a3, a1, a2
	sd	a3, -408(s0)
	.loc	84 29 43 is_stmt 0
	xor	a1, a1, a2
	sd	a1, -384(s0)
.Ltmp49686:
	.loc	4 29 43
	sw	a1, -72(s0)
	li	a1, 1
	sd	a1, -400(s0)
	sb	a1, -65(s0)
	.loc	4 53 23 is_stmt 1
	call	"ops.Of(block.Block(u32,.{ .fixed = 1 })).requireInt"
	ld	a1, -400(s0)
	ld	a2, -392(s0)
	ld	a0, -384(s0)
.Ltmp49687:
	.loc	4 54 34
	sw	a0, -64(s0)
	sb	a1, -57(s0)
	slli	a1, a0, 32
	.loc	4 65 51
	srli	a3, a1, 32
	sd	a3, -56(s0)
	.loc	4 66 40
	sb	a2, -41(s0)
	.loc	4 69 41
	sd	a1, -40(s0)
	.loc	4 70 41
	srliw	a0, a0, 1
	sd	a0, -32(s0)
	sd	a0, -376(s0)
	.loc	4 73 17
	j	.LBB1661_3
.Ltmp49688:
.LBB1661_1:
	.loc	4 0 17 is_stmt 0
	ld	a0, -440(s0)
	.loc	74 27 26 is_stmt 1
	sw	a0, -20(s0)
	.loc	74 27 48 is_stmt 0
	lw	a0, -20(s0)
	.cfi_def_cfa sp, 448
	.loc	74 27 5 epilogue_begin
	ld	ra, 440(sp)
	ld	s0, 432(sp)
	.cfi_restore ra
	.cfi_restore s0
	addi	sp, sp, 448
	.cfi_def_cfa_offset 0
	ret
.LBB1661_2:
	.cfi_restore_state
	.loc	74 0 5
	ld	a0, -408(s0)
	ld	a1, -448(s0)
.Ltmp49689:
	.loc	84 29 43 is_stmt 1
	addw	a0, a0, a1
	sd	a0, -440(s0)
	.loc	84 29 13 is_stmt 0
	j	.LBB1661_1
.LBB1661_3:
	.loc	84 0 13
	ld	a0, -376(s0)
	sd	a0, -448(s0)
.Ltmp49690:
	.loc	4 54 13 is_stmt 1
	j	.LBB1661_2
.Ltmp49691:
.Lfunc_end1661:
	.size	"zev-riscv-word-proof.wordFloor", .Lfunc_end1661-"zev-riscv-word-proof.wordFloor"
	.cfi_endproc

"zev-riscv-word-proof.words":
.Lfunc_begin0:
	.file	74 "/tmp" "zev-riscv-word-proof.zig"
	.loc	74 30 0
	.cfi_startproc
	addi	sp, sp, -672
	.cfi_def_cfa_offset 672
	sd	ra, 664(sp)
	sd	s0, 656(sp)
	.cfi_offset ra, -8
	.cfi_offset s0, -16
	addi	s0, sp, 672
	.cfi_def_cfa s0, 0
	.cfi_remember_state
	andi	sp, sp, -32
	sd	a1, 48(sp)
.Ltmp0:
	.loc	74 30 61 prologue_end
	sd	a0, 136(sp)
	sd	a1, 144(sp)
	li	a1, 32
	sd	a1, 64(sp)
	sd	a1, 424(sp)
	addi	a1, sp, 152
	sd	a1, 416(sp)
	li	a1, 0
	sd	a1, 408(sp)
	.loc	74 32 28
	lwu	a2, 8(a0)
	lwu	a1, 12(a0)
	slli	a1, a1, 32
	or	a1, a1, a2
	sd	a1, 440(sp)
	lwu	a1, 0(a0)
	lwu	a0, 4(a0)
	slli	a0, a0, 32
	or	a0, a0, a1
	sd	a0, 432(sp)
	lw	a0, 432(sp)
	sd	a0, 72(sp)
	lw	a1, 436(sp)
	sd	a1, 80(sp)
	lw	a2, 440(sp)
	sd	a2, 88(sp)
	lw	a3, 444(sp)
	sd	a3, 96(sp)
.Ltmp1:
	.loc	4 32 28 is_stmt 0
	sw	a3, 460(sp)
	sw	a2, 456(sp)
	sw	a1, 452(sp)
	sw	a0, 448(sp)
	li	a0, 1
	sd	a0, 56(sp)
	sb	a0, 479(sp)
	addi	a0, sp, 408
	.loc	4 53 23 is_stmt 1
	call	"ops.Of(block.Block(u32,.{ .fixed = 4 })).requireInt"
	ld	a4, 56(sp)
	ld	t0, 64(sp)
	ld	a3, 72(sp)
	ld	a2, 80(sp)
	ld	a1, 88(sp)
	ld	a0, 96(sp)
.Ltmp2:
	.loc	4 54 34
	sw	a0, 492(sp)
	sw	a1, 488(sp)
	sw	a2, 484(sp)
	sw	a3, 480(sp)
	sb	a4, 511(sp)
	slli	a4, a3, 32
	.loc	4 65 51
	srli	t1, a4, 32
	slli	a5, a2, 32
	srli	t2, a5, 32
	slli	a6, a1, 32
	srli	t3, a6, 32
	slli	a7, a0, 32
	srli	t4, a7, 32
	sd	t4, 536(sp)
	sd	t3, 528(sp)
	sd	t2, 520(sp)
	sd	t1, 512(sp)
	.loc	4 66 40
	sb	t0, 575(sp)
	.loc	4 69 41
	sd	a7, 600(sp)
	sd	a6, 592(sp)
	sd	a5, 584(sp)
	sd	a4, 576(sp)
	.loc	4 70 41
	srliw	a3, a3, 1
	srliw	a2, a2, 1
	srliw	a1, a1, 1
	srliw	a0, a0, 1
	sd	a0, 632(sp)
	sd	a1, 624(sp)
	sd	a2, 616(sp)
	sd	a3, 608(sp)
	sd	a3, 104(sp)
	sd	a2, 112(sp)
	sd	a1, 120(sp)
	sd	a0, 128(sp)
	.loc	4 73 17
	j	.LBB0_2
.Ltmp3:
.LBB0_1:
	.loc	4 0 17 is_stmt 0
	ld	a1, 48(sp)
	ld	a4, 40(sp)
	ld	a3, 32(sp)
	ld	a2, 24(sp)
	ld	a0, 16(sp)
	.loc	74 32 28 is_stmt 1
	sw	a4, 640(sp)
	sw	a3, 644(sp)
	sw	a2, 648(sp)
	sw	a0, 652(sp)
	lw	a0, 652(sp)
	sw	a0, 12(a1)
	lw	a0, 648(sp)
	sw	a0, 8(a1)
	lw	a0, 644(sp)
	sw	a0, 4(a1)
	lw	a0, 640(sp)
	sw	a0, 0(a1)
	.loc	74 32 28 epilogue_begin is_stmt 0
	addi	sp, s0, -672
	.cfi_def_cfa sp, 672
	ld	ra, 664(sp)
	ld	s0, 656(sp)
	.cfi_restore ra
	.cfi_restore s0
	addi	sp, sp, 672
	.cfi_def_cfa_offset 0
	ret
.LBB0_2:
	.cfi_restore_state
	.loc	74 0 28
	ld	a3, 104(sp)
	ld	a2, 112(sp)
	ld	a1, 120(sp)
	ld	a0, 128(sp)
	sd	a3, 40(sp)
	sd	a2, 32(sp)
	sd	a1, 24(sp)
	sd	a0, 16(sp)
.Ltmp4:
	.loc	4 54 13 is_stmt 1
	j	.LBB0_1
.Ltmp5:
.Lfunc_end0:
	.size	"zev-riscv-word-proof.words", .Lfunc_end0-"zev-riscv-word-proof.words"
	.cfi_endproc
