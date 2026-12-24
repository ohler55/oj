// Copyright (c) 2011 Peter Ohler. All rights reserved.
// Licensed under the MIT License. See LICENSE file in the project root for license details.

#include "val_stack.h"

#include "odd.h"
#include "oj.h"

static void stack_mark(void *ptr) {
    ValStack stack = (ValStack)ptr;
    Val      v;

    if (NULL == ptr) {
        return;
    }
    {
        size_t i;

        for (i = 0; i < stack->pcnt; i++) {
            rb_gc_mark(stack->pairs[i]);
        }
    }
    if (NULL != stack->circ_array) {
        oj_circ_array_mark(stack->circ_array);
    }
    // The finished top-level value stays in head->val after it is popped, and
    // is read again once the parser reaches the end of the input.
    if (stack->head == stack->tail && Qundef != stack->head->val) {
        rb_gc_mark(stack->head->val);
    }
    for (v = stack->head; v < stack->tail; v++) {
        if (Qnil != v->val && Qundef != v->val) {
            rb_gc_mark(v->val);
        }
        if (Qnil != v->key_val && Qundef != v->key_val) {
            rb_gc_mark(v->key_val);
        }
        if (Qnil != v->clas && Qundef != v->clas) {
            rb_gc_mark(v->clas);
        }
        if (NULL != v->odd_args) {
            VALUE *a;
            int    i;

            for (i = v->odd_args->odd->attr_cnt, a = v->odd_args->args; 0 < i; i--, a++) {
                if (Qnil != *a) {
                    rb_gc_mark(*a);
                }
            }
        }
    }
}

static const rb_data_type_t oj_stack_type = {
    "Oj/stack",
    {
        stack_mark,
        NULL,
        NULL,
    },
    0,
    0,
};

VALUE
oj_stack_init(ValStack stack, CircArray circ_array) {
    stack->head            = stack->base;
    stack->end             = stack->base + sizeof(stack->base) / sizeof(struct _val);
    stack->tail            = stack->head;
    stack->pairs           = stack->pbase;
    stack->pcnt            = 0;
    stack->pend            = sizeof(stack->pbase) / sizeof(VALUE);
    stack->circ_array      = circ_array;
    stack->head->val       = Qundef;
    stack->head->key       = NULL;
    stack->head->key_val   = Qundef;
    stack->head->classname = NULL;
    stack->head->odd_args  = NULL;
    stack->head->clas      = Qundef;
    stack->head->klen      = 0;
    stack->head->clen      = 0;
    stack->head->pcnt      = 0;
    stack->head->next      = NEXT_NONE;

    return TypedData_Wrap_Struct(oj_cstack_class, &oj_stack_type, stack);
}

const char *oj_stack_next_string(ValNext n) {
    switch (n) {
    case NEXT_ARRAY_NEW: return "array element or close";
    case NEXT_ARRAY_ELEMENT: return "array element";
    case NEXT_ARRAY_COMMA: return "comma";
    case NEXT_HASH_NEW: return "hash pair or close";
    case NEXT_HASH_KEY: return "hash key";
    case NEXT_HASH_COLON: return "colon";
    case NEXT_HASH_VALUE: return "hash value";
    case NEXT_HASH_COMMA: return "comma";
    case NEXT_NONE: break;
    default: break;
    }
    return "nothing";
}
