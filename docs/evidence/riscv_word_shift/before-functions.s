"zev-riscv-word-proof.vectorWord":
.Lfunc_begin1775:
	.loc	74 3 0
	.cfi_startproc
	addi	sp, sp, -336
	.cfi_def_cfa_offset 336
	sd	ra, 328(sp)
	sd	s0, 320(sp)
	.cfi_offset ra, -8
	.cfi_offset s0, -16
	addi	s0, sp, 336
	.cfi_def_cfa s0, 0
	sd	a0, -336(s0)
.Ltmp52125:
	.loc	74 3 38 prologue_end
	sw	a0, -316(s0)
	li	a1, 32
	sd	a1, -40(s0)
	addi	a1, s0, -312
	sd	a1, -48(s0)
	li	a1, 0
	sd	a1, -56(s0)
.Ltmp52126:
	.loc	5 5 24
	sw	a0, -28(s0)
	li	a0, 1
	sb	a0, -21(s0)
	addi	a0, s0, -56
	.loc	5 53 23
	call	"ops.Of(block.Block(u32,.{ .fixed = 1 })).requireInt"
	ld	a0, -336(s0)
	.loc	5 69 26
	srli	a0, a0, 1
	sd	a0, -328(s0)
	.loc	5 69 13 is_stmt 0
	j	.LBB1775_1
.Ltmp52127:
.LBB1775_1:
	.loc	5 0 13
	ld	a0, -328(s0)
	.loc	74 5 24 is_stmt 1
	sw	a0, -20(s0)
	.loc	74 5 42 is_stmt 0
	lw	a0, -20(s0)
	.cfi_def_cfa sp, 336
	.loc	74 5 5 epilogue_begin
	ld	ra, 328(sp)
	ld	s0, 320(sp)
	.cfi_restore ra
	.cfi_restore s0
	addi	sp, sp, 336
	.cfi_def_cfa_offset 0
	ret
.Ltmp52128:
.Lfunc_end1775:
	.size	"zev-riscv-word-proof.vectorWord", .Lfunc_end1775-"zev-riscv-word-proof.vectorWord"
	.cfi_endproc

"zev-riscv-word-proof.scalarWord":
.Lfunc_begin1667:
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
.Ltmp49700:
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
.Ltmp49701:
.Lfunc_end1667:
	.size	"zev-riscv-word-proof.scalarWord", .Lfunc_end1667-"zev-riscv-word-proof.scalarWord"
	.cfi_endproc

"zev-riscv-word-proof.alignedWord":
.Lfunc_begin7:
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
.Ltmp22:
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
.Ltmp23:
.Lfunc_end7:
	.size	"zev-riscv-word-proof.alignedWord", .Lfunc_end7-"zev-riscv-word-proof.alignedWord"
	.cfi_endproc

"zev-riscv-word-proof.signedWord":
.Lfunc_begin5:
	.loc	74 20 0
	.cfi_startproc
	addi	sp, sp, -336
	.cfi_def_cfa_offset 336
	sd	ra, 328(sp)
	sd	s0, 320(sp)
	.cfi_offset ra, -8
	.cfi_offset s0, -16
	addi	s0, sp, 336
	.cfi_def_cfa s0, 0
	sd	a0, -336(s0)
.Ltmp16:
	.loc	74 20 38 prologue_end
	sw	a0, -316(s0)
	li	a1, 32
	sd	a1, -40(s0)
	addi	a1, s0, -312
	sd	a1, -48(s0)
	li	a1, 0
	sd	a1, -56(s0)
.Ltmp17:
	.loc	5 22 24
	sw	a0, -28(s0)
	li	a0, 1
	sb	a0, -21(s0)
	addi	a0, s0, -56
	.loc	5 53 23
	call	"ops.Of(block.Block(i32,.{ .fixed = 1 })).requireInt"
	ld	a0, -336(s0)
	.loc	5 69 26
	srai	a0, a0, 1
	sd	a0, -328(s0)
	.loc	5 69 13 is_stmt 0
	j	.LBB5_1
.Ltmp18:
.LBB5_1:
	.loc	5 0 13
	ld	a0, -328(s0)
	.loc	74 22 24 is_stmt 1
	sw	a0, -20(s0)
	.loc	74 22 42 is_stmt 0
	lw	a0, -20(s0)
	.cfi_def_cfa sp, 336
	.loc	74 22 5 epilogue_begin
	ld	ra, 328(sp)
	ld	s0, 320(sp)
	.cfi_restore ra
	.cfi_restore s0
	addi	sp, sp, 336
	.cfi_def_cfa_offset 0
	ret
.Ltmp19:
.Lfunc_end5:
	.size	"zev-riscv-word-proof.signedWord", .Lfunc_end5-"zev-riscv-word-proof.signedWord"
	.cfi_endproc

"zev-riscv-word-proof.wordFloor":
.Lfunc_begin2:
	.loc	74 25 0
	.cfi_startproc
	addi	sp, sp, -384
	.cfi_def_cfa_offset 384
	sd	ra, 376(sp)
	sd	s0, 368(sp)
	.cfi_offset ra, -8
	.cfi_offset s0, -16
	addi	s0, sp, 384
	.cfi_def_cfa s0, 0
	.cfi_remember_state
	sd	a1, -376(s0)
	sd	a0, -368(s0)
.Ltmp6:
	.loc	74 25 41 prologue_end
	sw	a0, -328(s0)
	sw	a1, -324(s0)
	li	a2, 32
	sd	a2, -48(s0)
	addi	a2, s0, -320
	sd	a2, -56(s0)
	li	a2, 0
	sd	a2, -64(s0)
.Ltmp7:
	.file	75 "/Users/bytedance/project-z/zev/src/ops" "integer.zig"
	.loc	75 27 26
	sw	a0, -36(s0)
	sw	a1, -32(s0)
	addi	a0, s0, -64
	sd	a0, -360(s0)
	.loc	75 26 23
	call	"ops.integer.Of(block.Block(u32,.{ .fixed = 1 })).requireInt"
	ld	a2, -376(s0)
	ld	a1, -368(s0)
	ld	a0, -360(s0)
	.loc	75 29 13
	and	a3, a1, a2
	sd	a3, -352(s0)
	.loc	75 29 43 is_stmt 0
	xor	a1, a1, a2
	sd	a1, -344(s0)
.Ltmp8:
	.loc	5 29 43
	sw	a1, -28(s0)
	li	a1, 1
	sb	a1, -21(s0)
	.loc	5 53 23 is_stmt 1
	call	"ops.Of(block.Block(u32,.{ .fixed = 1 })).requireInt"
	ld	a0, -344(s0)
	.loc	5 69 26
	srli	a0, a0, 1
	sd	a0, -336(s0)
	.loc	5 69 13 is_stmt 0
	j	.LBB2_2
.Ltmp9:
.LBB2_1:
	.loc	5 0 13
	ld	a0, -384(s0)
	.loc	74 27 26 is_stmt 1
	sw	a0, -20(s0)
	.loc	74 27 48 is_stmt 0
	lw	a0, -20(s0)
	.cfi_def_cfa sp, 384
	.loc	74 27 5 epilogue_begin
	ld	ra, 376(sp)
	ld	s0, 368(sp)
	.cfi_restore ra
	.cfi_restore s0
	addi	sp, sp, 384
	.cfi_def_cfa_offset 0
	ret
.LBB2_2:
	.cfi_restore_state
	.loc	74 0 5
	ld	a0, -352(s0)
	ld	a1, -336(s0)
.Ltmp10:
	.loc	75 29 43 is_stmt 1
	addw	a0, a0, a1
	sd	a0, -384(s0)
	.loc	75 29 13 is_stmt 0
	j	.LBB2_1
.Ltmp11:
.Lfunc_end2:
	.size	"zev-riscv-word-proof.wordFloor", .Lfunc_end2-"zev-riscv-word-proof.wordFloor"
	.cfi_endproc

"zev-riscv-word-proof.words":
.Lfunc_begin0:
	.file	74 "/tmp" "zev-riscv-word-proof.zig"
	.loc	74 30 0
	.cfi_startproc
	addi	sp, sp, -448
	.cfi_def_cfa_offset 448
	sd	ra, 440(sp)
	sd	s0, 432(sp)
	.cfi_offset ra, -8
	.cfi_offset s0, -16
	addi	s0, sp, 448
	.cfi_def_cfa s0, 0
	sd	a1, -448(s0)
.Ltmp0:
	.loc	74 30 61 prologue_end
	sd	a0, -376(s0)
	sd	a1, -368(s0)
	li	a1, 32
	sd	a1, -88(s0)
	addi	a1, s0, -360
	sd	a1, -96(s0)
	li	a1, 0
	sd	a1, -104(s0)
	.loc	74 32 28
	lwu	a2, 8(a0)
	lwu	a1, 12(a0)
	slli	a1, a1, 32
	or	a1, a1, a2
	sd	a1, -72(s0)
	lwu	a1, 0(a0)
	lwu	a0, 4(a0)
	slli	a0, a0, 32
	or	a0, a0, a1
	sd	a0, -80(s0)
	lw	a0, -80(s0)
	sd	a0, -416(s0)
	lw	a1, -76(s0)
	sd	a1, -424(s0)
	lw	a2, -72(s0)
	sd	a2, -432(s0)
	lw	a3, -68(s0)
	sd	a3, -440(s0)
.Ltmp1:
	.loc	5 32 28 is_stmt 0
	sw	a3, -52(s0)
	sw	a2, -56(s0)
	sw	a1, -60(s0)
	sw	a0, -64(s0)
	li	a0, 1
	sb	a0, -33(s0)
	addi	a0, s0, -104
	.loc	5 53 23 is_stmt 1
	call	"ops.Of(block.Block(u32,.{ .fixed = 4 })).requireInt"
	ld	a0, -440(s0)
	ld	a1, -432(s0)
	ld	a2, -424(s0)
	ld	a3, -416(s0)
	.loc	5 69 26
	srliw	a0, a0, 1
	srliw	a1, a1, 1
	srliw	a2, a2, 1
	srliw	a3, a3, 1
	sd	a3, -408(s0)
	sd	a2, -400(s0)
	sd	a1, -392(s0)
	sd	a0, -384(s0)
	.loc	5 69 13 is_stmt 0
	j	.LBB0_1
.Ltmp2:
.LBB0_1:
	.loc	5 0 13
	ld	a1, -448(s0)
	ld	a4, -408(s0)
	ld	a3, -400(s0)
	ld	a2, -392(s0)
	ld	a0, -384(s0)
	.loc	74 32 28 is_stmt 1
	sw	a4, -32(s0)
	sw	a3, -28(s0)
	sw	a2, -24(s0)
	sw	a0, -20(s0)
	lw	a0, -20(s0)
	sw	a0, 12(a1)
	lw	a0, -24(s0)
	sw	a0, 8(a1)
	lw	a0, -28(s0)
	sw	a0, 4(a1)
	lw	a0, -32(s0)
	sw	a0, 0(a1)
	.cfi_def_cfa sp, 448
	.loc	74 32 28 epilogue_begin is_stmt 0
	ld	ra, 440(sp)
	ld	s0, 432(sp)
	.cfi_restore ra
	.cfi_restore s0
	addi	sp, sp, 448
	.cfi_def_cfa_offset 0
	ret
.Ltmp3:
.Lfunc_end0:
	.size	"zev-riscv-word-proof.words", .Lfunc_end0-"zev-riscv-word-proof.words"
	.cfi_endproc
