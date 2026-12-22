// SPDX-License-Identifier: GPL-2.0-only
/* KUnit tests for the isolated synthetic provider state machine experiment. */
#include <kunit/test.h>
#include <linux/atomic.h>
#include <linux/completion.h>
#include <linux/err.h>
#include <linux/errno.h>
#include <linux/jiffies.h>
#include <linux/kthread.h>
#include <linux/sched.h>
#include <linux/sched/task.h>
#include <linux/slab.h>
#include <linux/wait.h>

#include "provider-state.h"

#define TEST_PROVIDER_MAGIC	0x50525644u
#define TEST_PROVIDER_POISON	0xdeadbeefu
#define TEST_WAIT_MS		2000u
#define TEST_NEGATIVE_MS	100u

struct test_provider {
	struct provider base;
	u32 magic;
	int ret;
	int last_arg;
	bool block_once;
	atomic_t calls;
	atomic_t completed;
	atomic_t bad_magic;
	atomic_t after_detach_calls;
	atomic_t detach_returned;
	struct completion op_entered;
	struct completion op_release;
	struct completion op_completed;
};

static int test_provider_call(struct provider *prov, int arg)
{
	struct test_provider *tp =
		container_of(prov, struct test_provider, base);

	if (atomic_read(&tp->detach_returned))
		atomic_inc(&tp->after_detach_calls);
	if (READ_ONCE(tp->magic) != TEST_PROVIDER_MAGIC) {
		atomic_inc(&tp->bad_magic);
		return -EIO;
	}

	atomic_inc(&tp->calls);
	tp->last_arg = arg;

	if (tp->block_once) {
		tp->block_once = false;
		complete(&tp->op_entered);
		if (wait_for_completion_timeout(&tp->op_release,
				msecs_to_jiffies(TEST_WAIT_MS)) == 0)
			return -ETIMEDOUT;
	}

	if (atomic_read(&tp->detach_returned))
		atomic_inc(&tp->after_detach_calls);
	if (READ_ONCE(tp->magic) != TEST_PROVIDER_MAGIC) {
		atomic_inc(&tp->bad_magic);
		return -EIO;
	}

	atomic_inc(&tp->completed);
	complete(&tp->op_completed);
	return tp->ret;
}

static const struct provider_ops test_provider_ops = {
	.call = test_provider_call,
};

static void init_test_provider(struct test_provider *tp, int ret)
{
	memset(tp, 0, sizeof(*tp));
	tp->base.ops = &test_provider_ops;
	tp->magic = TEST_PROVIDER_MAGIC;
	tp->ret = ret;
	atomic_set(&tp->calls, 0);
	atomic_set(&tp->completed, 0);
	atomic_set(&tp->bad_magic, 0);
	atomic_set(&tp->after_detach_calls, 0);
	atomic_set(&tp->detach_returned, 0);
	init_completion(&tp->op_entered);
	init_completion(&tp->op_release);
	init_completion(&tp->op_completed);
}

static void provider_state_no_provider_and_attached_test(struct kunit *test)
{
	struct provider_endpoint ep;
	struct test_provider tp;

	provider_state_ep_init(&ep);
	KUNIT_EXPECT_EQ(test, provider_state_ep_get_state(&ep),
			PROVIDER_STATE_EMPTY);
	KUNIT_EXPECT_EQ(test, provider_state_ep_call(&ep, 1), -ENODEV);
	KUNIT_EXPECT_EQ(test, provider_state_ep_detach(&ep), -ENODEV);
	KUNIT_EXPECT_EQ(test, provider_state_ep_cleanup(&ep), 0);
	KUNIT_EXPECT_EQ(test, provider_state_ep_attach(&ep, NULL), -EINVAL);
	KUNIT_EXPECT_EQ(test, provider_state_ep_call(NULL, 1), -EINVAL);
	KUNIT_EXPECT_EQ(test, provider_state_ep_detach(NULL), -EINVAL);

	init_test_provider(&tp, 0x1234);
	KUNIT_ASSERT_EQ(test, provider_state_ep_attach(&ep, &tp.base), 0);
	KUNIT_EXPECT_EQ(test, provider_state_ep_get_state(&ep),
			PROVIDER_STATE_ACTIVE);
	KUNIT_EXPECT_EQ(test, provider_state_ep_cleanup(&ep), -EBUSY);
	KUNIT_EXPECT_EQ(test, provider_state_ep_call(&ep, 0x77), 0x1234);
	KUNIT_EXPECT_EQ(test, atomic_read(&tp.calls), 1);
	KUNIT_EXPECT_EQ(test, tp.last_arg, 0x77);
	KUNIT_EXPECT_EQ(test, provider_state_ep_detach(&ep), 0);
	KUNIT_EXPECT_EQ(test, provider_state_ep_get_state(&ep),
			PROVIDER_STATE_EMPTY);
	KUNIT_EXPECT_EQ(test, provider_state_ep_call(&ep, 0x88), -ENODEV);
	KUNIT_EXPECT_EQ(test, atomic_read(&tp.calls), 1);
	KUNIT_EXPECT_EQ(test, provider_state_ep_cleanup(&ep), 0);
}

static void provider_state_duplicate_attach_isolation_test(struct kunit *test)
{
	struct provider_endpoint ep1, ep2;
	struct test_provider tp_a, tp_b;

	provider_state_ep_init(&ep1);
	provider_state_ep_init(&ep2);
	init_test_provider(&tp_a, 0x0a0a);
	init_test_provider(&tp_b, 0x0b0b);

	KUNIT_ASSERT_EQ(test, provider_state_ep_attach(&ep1, &tp_a.base), 0);
	KUNIT_ASSERT_EQ(test, provider_state_ep_attach(&ep2, &tp_b.base), 0);

	KUNIT_EXPECT_EQ(test, provider_state_ep_attach(&ep1, &tp_b.base),
			-EBUSY);
	KUNIT_EXPECT_EQ(test, provider_state_ep_attach(&ep2, &tp_a.base),
			-EBUSY);
	KUNIT_EXPECT_EQ(test, provider_state_ep_attach(&ep1, &tp_a.base),
			-EBUSY);
	KUNIT_EXPECT_EQ(test, atomic_read(&tp_a.calls), 0);
	KUNIT_EXPECT_EQ(test, atomic_read(&tp_b.calls), 0);

	KUNIT_EXPECT_EQ(test, provider_state_ep_call(&ep1, 11), 0x0a0a);
	KUNIT_EXPECT_EQ(test, provider_state_ep_call(&ep2, 22), 0x0b0b);
	KUNIT_EXPECT_EQ(test, atomic_read(&tp_a.calls), 1);
	KUNIT_EXPECT_EQ(test, atomic_read(&tp_b.calls), 1);
	KUNIT_EXPECT_EQ(test, tp_a.last_arg, 11);
	KUNIT_EXPECT_EQ(test, tp_b.last_arg, 22);

	KUNIT_EXPECT_EQ(test, provider_state_ep_attach(&ep1, &tp_b.base),
			-EBUSY);
	KUNIT_EXPECT_EQ(test, provider_state_ep_call(&ep1, 33), 0x0a0a);
	KUNIT_EXPECT_EQ(test, atomic_read(&tp_a.calls), 2);
	KUNIT_EXPECT_EQ(test, atomic_read(&tp_b.calls), 1);
	KUNIT_EXPECT_EQ(test, tp_a.last_arg, 33);
	KUNIT_EXPECT_EQ(test, tp_b.last_arg, 22);

	KUNIT_EXPECT_EQ(test, provider_state_ep_detach(&ep1), 0);
	KUNIT_EXPECT_EQ(test, provider_state_ep_call(&ep1, 44), -ENODEV);
	KUNIT_EXPECT_EQ(test, provider_state_ep_call(&ep2, 55), 0x0b0b);
	KUNIT_EXPECT_EQ(test, atomic_read(&tp_a.calls), 2);
	KUNIT_EXPECT_EQ(test, atomic_read(&tp_b.calls), 2);
	KUNIT_EXPECT_EQ(test, tp_b.last_arg, 55);
	KUNIT_EXPECT_EQ(test, provider_state_ep_attach(&ep2, &tp_a.base),
			-EBUSY);

	KUNIT_EXPECT_EQ(test, provider_state_ep_cleanup(&ep1), 0);
	KUNIT_EXPECT_EQ(test, provider_state_ep_detach(&ep2), 0);
	KUNIT_EXPECT_EQ(test, provider_state_ep_cleanup(&ep2), 0);
}

struct race_fixture {
	struct provider_endpoint ep;
	struct test_provider *tp;
	struct task_struct *op_task;
	struct task_struct *detach_task;
	struct completion detach_done;
	int op_ret;
	int detach_ret;
	bool ep_initialized;
	bool tp_freed;
};

static int race_op_thread(void *data)
{
	struct race_fixture *f = data;

	f->op_ret = provider_state_ep_call(&f->ep, 777);
	return 0;
}

static int race_detach_thread(void *data)
{
	struct race_fixture *f = data;

	f->detach_ret = provider_state_ep_detach(&f->ep);
	if (f->tp) {
		atomic_set(&f->tp->detach_returned, 1);
		WRITE_ONCE(f->tp->magic, TEST_PROVIDER_POISON);
	}
	complete(&f->detach_done);
	return 0;
}

static struct task_struct *spawn_test_thread(int (*fn)(void *), void *data,
						 const char *name)
{
	struct task_struct *task;

	task = kthread_create(fn, data, "%s", name);
	if (IS_ERR(task))
		return task;
	get_task_struct(task);
	wake_up_process(task);
	return task;
}

static void stop_thread(struct task_struct **task)
{
	struct task_struct *t = *task;

	if (!t)
		return;
	*task = NULL;
	if (!IS_ERR(t))
		kthread_stop_put(t);
}

static void race_cleanup(void *data)
{
	struct race_fixture *f = data;

	if (f->tp)
		complete_all(&f->tp->op_release);
	stop_thread(&f->op_task);
	stop_thread(&f->detach_task);
	if (f->ep_initialized) {
		provider_state_ep_detach(&f->ep);
		provider_state_ep_cleanup(&f->ep);
	}
	if (f->tp && !f->tp_freed)
		kfree(f->tp);
}

static void provider_state_detach_drains_and_race_test(struct kunit *test)
{
	struct race_fixture *f;
	struct test_provider *other;
	int ret;

	f = kunit_kzalloc(test, sizeof(*f), GFP_KERNEL);
	KUNIT_ASSERT_NOT_NULL(test, f);
	f->tp = kzalloc(sizeof(*f->tp), GFP_KERNEL);
	KUNIT_ASSERT_NOT_NULL(test, f->tp);
	init_test_provider(f->tp, 0x2222);
	init_completion(&f->detach_done);
	provider_state_ep_init(&f->ep);
	f->ep_initialized = true;

	ret = kunit_add_action_or_reset(test, race_cleanup, f);
	KUNIT_ASSERT_EQ(test, ret, 0);

	other = kunit_kzalloc(test, sizeof(*other), GFP_KERNEL);
	KUNIT_ASSERT_NOT_NULL(test, other);
	init_test_provider(other, 0x3333);

	KUNIT_ASSERT_EQ(test, provider_state_ep_attach(&f->ep, &f->tp->base),
			0);
	f->tp->block_once = true;

	f->op_task = spawn_test_thread(race_op_thread, f, "prov-race-op");
	KUNIT_ASSERT_FALSE(test, IS_ERR_OR_NULL(f->op_task));
	KUNIT_ASSERT_GT(test, wait_for_completion_timeout(&f->tp->op_entered,
			msecs_to_jiffies(TEST_WAIT_MS)), 0);

	f->detach_task = spawn_test_thread(race_detach_thread, f,
					  "prov-race-detach");
	KUNIT_ASSERT_FALSE(test, IS_ERR_OR_NULL(f->detach_task));

	KUNIT_ASSERT_GT(test, wait_event_timeout(f->ep.drain_wq,
			provider_state_ep_get_state(&f->ep) ==
			PROVIDER_STATE_DRAINING,
			msecs_to_jiffies(TEST_WAIT_MS)), 0);
	KUNIT_EXPECT_EQ(test, provider_state_ep_get_state(&f->ep),
			PROVIDER_STATE_DRAINING);
	KUNIT_EXPECT_EQ(test, provider_state_ep_cleanup(&f->ep), -EBUSY);

	KUNIT_EXPECT_EQ(test, provider_state_ep_call(&f->ep, 999), -ENODEV);
	KUNIT_EXPECT_EQ(test, atomic_read(&f->tp->calls), 1);
	KUNIT_EXPECT_EQ(test, f->tp->last_arg, 777);

	KUNIT_EXPECT_EQ(test, provider_state_ep_attach(&f->ep,
			&other->base), -EBUSY);
	KUNIT_EXPECT_EQ(test, atomic_read(&other->calls), 0);

	KUNIT_EXPECT_EQ(test, wait_for_completion_timeout(&f->detach_done,
			msecs_to_jiffies(TEST_NEGATIVE_MS)), 0);
	KUNIT_EXPECT_FALSE(test, completion_done(&f->tp->op_completed));

	complete(&f->tp->op_release);
	KUNIT_ASSERT_GT(test, wait_for_completion_timeout(
			&f->tp->op_completed,
			msecs_to_jiffies(TEST_WAIT_MS)), 0);
	KUNIT_ASSERT_GT(test, wait_for_completion_timeout(&f->detach_done,
			msecs_to_jiffies(TEST_WAIT_MS)), 0);

	stop_thread(&f->op_task);
	stop_thread(&f->detach_task);

	KUNIT_EXPECT_EQ(test, f->detach_ret, 0);
	KUNIT_EXPECT_EQ(test, f->op_ret, 0x2222);
	KUNIT_EXPECT_EQ(test, atomic_read(&f->tp->bad_magic), 0);
	KUNIT_EXPECT_EQ(test, atomic_read(&f->tp->after_detach_calls), 0);
	KUNIT_EXPECT_EQ(test, atomic_read(&f->tp->calls), 1);
	KUNIT_EXPECT_EQ(test, atomic_read(&f->tp->completed), 1);
	KUNIT_EXPECT_EQ(test, READ_ONCE(f->tp->magic),
			TEST_PROVIDER_POISON);
	KUNIT_EXPECT_EQ(test, provider_state_ep_get_state(&f->ep),
			PROVIDER_STATE_EMPTY);

	kfree(f->tp);
	f->tp_freed = true;
	f->tp = NULL;

	KUNIT_EXPECT_EQ(test, provider_state_ep_call(&f->ep, 1000), -ENODEV);
	KUNIT_ASSERT_EQ(test, provider_state_ep_attach(&f->ep,
			&other->base), 0);
	KUNIT_EXPECT_EQ(test, provider_state_ep_call(&f->ep, 55), 0x3333);
	KUNIT_EXPECT_EQ(test, atomic_read(&other->calls), 1);
	KUNIT_EXPECT_EQ(test, other->last_arg, 55);
	KUNIT_EXPECT_EQ(test, provider_state_ep_detach(&f->ep), 0);
	KUNIT_EXPECT_EQ(test, provider_state_ep_cleanup(&f->ep), 0);
}

static void provider_state_reattach_new_ctx_test(struct kunit *test)
{
	struct provider_endpoint ep;
	struct test_provider oldp, newp;

	provider_state_ep_init(&ep);
	init_test_provider(&oldp, 0x1111);
	init_test_provider(&newp, 0x2222);

	KUNIT_ASSERT_EQ(test, provider_state_ep_attach(&ep, &oldp.base), 0);
	KUNIT_EXPECT_EQ(test, provider_state_ep_call(&ep, 1), 0x1111);
	KUNIT_EXPECT_EQ(test, atomic_read(&oldp.calls), 1);
	KUNIT_EXPECT_EQ(test, provider_state_ep_detach(&ep), 0);
	KUNIT_EXPECT_EQ(test, provider_state_ep_get_state(&ep),
			PROVIDER_STATE_EMPTY);

	KUNIT_ASSERT_EQ(test, provider_state_ep_attach(&ep, &newp.base), 0);
	KUNIT_EXPECT_EQ(test, provider_state_ep_call(&ep, 2), 0x2222);
	KUNIT_EXPECT_EQ(test, atomic_read(&newp.calls), 1);
	KUNIT_EXPECT_EQ(test, newp.last_arg, 2);
	KUNIT_EXPECT_EQ(test, atomic_read(&oldp.calls), 1);
	KUNIT_EXPECT_EQ(test, oldp.last_arg, 1);
	KUNIT_EXPECT_EQ(test, provider_state_ep_detach(&ep), 0);

	KUNIT_EXPECT_EQ(test, provider_state_ep_call(&ep, 3), -ENODEV);
	KUNIT_EXPECT_EQ(test, atomic_read(&oldp.calls), 1);
	KUNIT_EXPECT_EQ(test, atomic_read(&newp.calls), 1);
	KUNIT_EXPECT_EQ(test, provider_state_ep_cleanup(&ep), 0);
}

static struct kunit_case provider_state_test_cases[] = {
	KUNIT_CASE(provider_state_no_provider_and_attached_test),
	KUNIT_CASE(provider_state_duplicate_attach_isolation_test),
	KUNIT_CASE(provider_state_detach_drains_and_race_test),
	KUNIT_CASE(provider_state_reattach_new_ctx_test),
	{}
};

static struct kunit_suite provider_state_test_suite = {
	.name = "provider-state-experiment",
	.test_cases = provider_state_test_cases,
};

kunit_test_suite(provider_state_test_suite);

MODULE_LICENSE("GPL");
