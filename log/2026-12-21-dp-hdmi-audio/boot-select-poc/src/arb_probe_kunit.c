// SPDX-License-Identifier: GPL-2.0-only
#include <kunit/test.h>
#include <linux/errno.h>
#include "arb_probe_state.h"

static void arb_test_panel_present(struct kunit *test)
{
	struct arb_probe arb;

	arb_probe_init(&arb);
	/* Bridge reports before a panel decision must not probe or own. */
	KUNIT_EXPECT_EQ(test, arb_probe_report(&arb, ARB_SRC_UXD,
					       ARB_OUTCOME_SUCCESS), -EINVAL);
	KUNIT_EXPECT_EQ(test, arb_probe_get_state(&arb), ARB_STATE_STARTING);
	KUNIT_EXPECT_EQ(test, arb_probe_report(&arb, ARB_SRC_PANEL,
					       ARB_OUTCOME_SUCCESS), 0);
	KUNIT_EXPECT_EQ(test, arb_probe_get_state(&arb),
			ARB_STATE_OWNER_PANEL);
	KUNIT_EXPECT_TRUE(test, arb_probe_is_final(ARB_STATE_OWNER_PANEL));
	KUNIT_EXPECT_EQ(test, arb_probe_action(ARB_STATE_OWNER_PANEL),
			ARB_ACTION_USE_PANEL);
	/* No bridge probe and no deferred/polling transition occurred. */
	KUNIT_EXPECT_EQ(test, arb.uxd_deferred, 0);
	KUNIT_EXPECT_EQ(test, arb.uxc_deferred, 0);
	KUNIT_EXPECT_EQ(test, arb_probe_report(&arb, ARB_SRC_UXD,
					       ARB_OUTCOME_SUCCESS), -EINVAL);
	KUNIT_EXPECT_EQ(test, arb_probe_get_state(&arb),
			ARB_STATE_OWNER_PANEL);
	arb_probe_destroy(&arb);
}

static void arb_test_uxd_owner_rejects_uxc(struct kunit *test)
{
	struct arb_probe arb;

	arb_probe_init(&arb);
	KUNIT_ASSERT_EQ(test, arb_probe_report(&arb, ARB_SRC_PANEL,
					       ARB_OUTCOME_ABSENT), 0);
	KUNIT_ASSERT_EQ(test, arb_probe_get_state(&arb),
			ARB_STATE_UXD_PROBING);
	KUNIT_ASSERT_EQ(test, arb_probe_report(&arb, ARB_SRC_UXD,
					       ARB_OUTCOME_SUCCESS), 0);
	KUNIT_ASSERT_EQ(test, arb_probe_get_state(&arb),
			ARB_STATE_OWNER_UXD);
	/* UXC attempt after UXD success is rejected with no state effect. */
	KUNIT_EXPECT_EQ(test, arb_probe_report(&arb, ARB_SRC_UXC,
					       ARB_OUTCOME_DEFER), -EINVAL);
	KUNIT_EXPECT_EQ(test, arb_probe_get_state(&arb),
			ARB_STATE_OWNER_UXD);
	KUNIT_EXPECT_EQ(test, arb_probe_report(&arb, ARB_SRC_UXC,
					       ARB_OUTCOME_SUCCESS), -EEXIST);
	KUNIT_EXPECT_EQ(test, arb_probe_get_state(&arb),
			ARB_STATE_OWNER_UXD);
	KUNIT_EXPECT_EQ(test, arb_probe_report(&arb, ARB_SRC_UXD,
					       ARB_OUTCOME_SUCCESS), 0);
	KUNIT_EXPECT_EQ(test, arb_probe_get_state(&arb),
			ARB_STATE_OWNER_UXD);
	arb_probe_destroy(&arb);
}

static void arb_test_uxc_owner_after_uxd_absent(struct kunit *test)
{
	struct arb_probe arb;

	arb_probe_init(&arb);
	KUNIT_ASSERT_EQ(test, arb_probe_report(&arb, ARB_SRC_PANEL,
					       ARB_OUTCOME_ABSENT), 0);
	KUNIT_ASSERT_EQ(test, arb_probe_report(&arb, ARB_SRC_UXD,
					       ARB_OUTCOME_ABSENT), 0);
	KUNIT_ASSERT_EQ(test, arb_probe_get_state(&arb),
			ARB_STATE_UXC_PROBING);
	KUNIT_ASSERT_EQ(test, arb_probe_report(&arb, ARB_SRC_UXC,
					       ARB_OUTCOME_SUCCESS), 0);
	KUNIT_ASSERT_EQ(test, arb_probe_get_state(&arb),
			ARB_STATE_OWNER_UXC);
	/* A later UXD report cannot steal ownership. */
	KUNIT_EXPECT_EQ(test, arb_probe_report(&arb, ARB_SRC_UXD,
					       ARB_OUTCOME_SUCCESS), -EEXIST);
	KUNIT_EXPECT_EQ(test, arb_probe_get_state(&arb),
			ARB_STATE_OWNER_UXC);
	KUNIT_EXPECT_EQ(test, arb_probe_report(&arb, ARB_SRC_UXD,
					       ARB_OUTCOME_ABSENT), -EINVAL);
	KUNIT_EXPECT_EQ(test, arb_probe_get_state(&arb),
			ARB_STATE_OWNER_UXC);
	arb_probe_destroy(&arb);
}

static void arb_test_uxd_defer_then_success(struct kunit *test)
{
	struct arb_probe arb;

	arb_probe_init(&arb);
	KUNIT_ASSERT_EQ(test, arb_probe_report(&arb, ARB_SRC_PANEL,
					       ARB_OUTCOME_ABSENT), 0);
	KUNIT_ASSERT_EQ(test, arb_probe_report(&arb, ARB_SRC_UXD,
					       ARB_OUTCOME_DEFER), 0);
	/* Targeted assertion: transient defer must not resolve UXD as absent. */
	KUNIT_ASSERT_EQ(test, arb_probe_get_state(&arb),
			ARB_STATE_UXD_PROBING);
	KUNIT_ASSERT_FALSE(test, arb.uxd_resolved);
	KUNIT_ASSERT_EQ(test, arb.uxd_deferred, 1);
	KUNIT_ASSERT_EQ(test, arb_probe_report(&arb, ARB_SRC_UXD,
					       ARB_OUTCOME_SUCCESS), 0);
	KUNIT_ASSERT_EQ(test, arb_probe_get_state(&arb),
			ARB_STATE_OWNER_UXD);
	KUNIT_EXPECT_EQ(test, arb_probe_action(arb_probe_get_state(&arb)),
			ARB_ACTION_USE_HDMI);
	arb_probe_destroy(&arb);
}

static void arb_test_defer_absent_sequence_to_uxc(struct kunit *test)
{
	struct arb_probe arb;

	arb_probe_init(&arb);
	KUNIT_ASSERT_EQ(test, arb_probe_report(&arb, ARB_SRC_PANEL,
					       ARB_OUTCOME_ABSENT), 0);
	/* UXD transient defer does not advance the candidate order. */
	KUNIT_ASSERT_EQ(test, arb_probe_report(&arb, ARB_SRC_UXD,
					       ARB_OUTCOME_DEFER), 0);
	KUNIT_ASSERT_EQ(test, arb_probe_get_state(&arb),
			ARB_STATE_UXD_PROBING);
	/* Definitive UXD absence allows UXC probing. */
	KUNIT_ASSERT_EQ(test, arb_probe_report(&arb, ARB_SRC_UXD,
					       ARB_OUTCOME_ABSENT), 0);
	KUNIT_ASSERT_EQ(test, arb_probe_get_state(&arb),
			ARB_STATE_UXC_PROBING);
	/* UXC transient defer stays retryable and isolated from UXD state. */
	KUNIT_ASSERT_EQ(test, arb_probe_report(&arb, ARB_SRC_UXC,
					       ARB_OUTCOME_DEFER), 0);
	KUNIT_ASSERT_EQ(test, arb_probe_get_state(&arb),
			ARB_STATE_UXC_PROBING);
	KUNIT_ASSERT_FALSE(test, arb.uxc_resolved);
	/* UXD failure isolation: UXD final fields stay absent, UXC can win. */
	KUNIT_EXPECT_EQ(test, arb.uxd_final, ARB_OUTCOME_ABSENT);
	KUNIT_EXPECT_EQ(test, arb.uxc_deferred, 1);
	KUNIT_ASSERT_EQ(test, arb_probe_report(&arb, ARB_SRC_UXC,
					       ARB_OUTCOME_SUCCESS), 0);
	KUNIT_ASSERT_EQ(test, arb_probe_get_state(&arb),
			ARB_STATE_OWNER_UXC);
	KUNIT_EXPECT_EQ(test, arb.uxc_final, ARB_OUTCOME_SUCCESS);
	arb_probe_destroy(&arb);
}

static void arb_test_both_absent_no_bridge(struct kunit *test)
{
	struct arb_probe arb;

	arb_probe_init(&arb);
	KUNIT_ASSERT_EQ(test, arb_probe_report(&arb, ARB_SRC_PANEL,
					       ARB_OUTCOME_ABSENT), 0);
	KUNIT_ASSERT_EQ(test, arb_probe_report(&arb, ARB_SRC_UXD,
					       ARB_OUTCOME_ABSENT), 0);
	KUNIT_ASSERT_EQ(test, arb_probe_report(&arb, ARB_SRC_UXC,
					       ARB_OUTCOME_ABSENT), 0);
	KUNIT_ASSERT_EQ(test, arb_probe_get_state(&arb),
			ARB_STATE_NO_BRIDGE);
	KUNIT_EXPECT_TRUE(test, arb_probe_is_final(ARB_STATE_NO_BRIDGE));
	/* Card-side policy skips HDMI link instead of deferring/retrying. */
	KUNIT_EXPECT_EQ(test, arb_probe_action(arb_probe_get_state(&arb)),
			ARB_ACTION_SKIP_HDMI);
	arb_probe_destroy(&arb);
}

static void arb_test_uxc_defer_during_uxd_probe(struct kunit *test)
{
	struct arb_probe arb;

	arb_probe_init(&arb);
	KUNIT_ASSERT_EQ(test, arb_probe_report(&arb, ARB_SRC_PANEL,
					       ARB_OUTCOME_ABSENT), 0);
	/* UXC defer while UXD probes is isolated and never final. */
	KUNIT_ASSERT_EQ(test, arb_probe_report(&arb, ARB_SRC_UXC,
					       ARB_OUTCOME_DEFER), 0);
	KUNIT_ASSERT_EQ(test, arb_probe_get_state(&arb),
			ARB_STATE_UXD_PROBING);
	KUNIT_ASSERT_FALSE(test,
			   arb_probe_is_final(arb_probe_get_state(&arb)));
	KUNIT_EXPECT_EQ(test, arb.uxc_deferred, 1);
	KUNIT_EXPECT_FALSE(test, arb.uxc_resolved);
	KUNIT_ASSERT_EQ(test, arb_probe_report(&arb, ARB_SRC_UXD,
					       ARB_OUTCOME_SUCCESS), 0);
	KUNIT_ASSERT_EQ(test, arb_probe_get_state(&arb),
			ARB_STATE_OWNER_UXD);
	/* UXC after decisive UXD success cannot become owner. */
	KUNIT_EXPECT_EQ(test, arb_probe_report(&arb, ARB_SRC_UXC,
					       ARB_OUTCOME_SUCCESS), -EEXIST);
	KUNIT_EXPECT_EQ(test, arb_probe_get_state(&arb),
			ARB_STATE_OWNER_UXD);
	arb_probe_destroy(&arb);
}

static void arb_test_invalid_events_preserve_owner(struct kunit *test)
{
	struct arb_probe arb;

	/* Null/invalid events fail safely. */
	KUNIT_EXPECT_EQ(test, arb_probe_report(NULL, ARB_SRC_PANEL,
					       ARB_OUTCOME_SUCCESS), -EINVAL);
	arb_probe_init(&arb);
	KUNIT_EXPECT_EQ(test, arb_probe_report(&arb,
					       (enum arb_source)99,
					       ARB_OUTCOME_SUCCESS), -EINVAL);
	KUNIT_EXPECT_EQ(test, arb_probe_report(&arb, ARB_SRC_PANEL,
					       (enum arb_outcome)99), -EINVAL);
	KUNIT_EXPECT_EQ(test, arb_probe_report(&arb, (enum arb_source)99,
					       ARB_OUTCOME_SUCCESS), -EINVAL);
	KUNIT_EXPECT_EQ(test, arb_probe_get_state(&arb), ARB_STATE_STARTING);

	/* Invalid transitions after ownership leave the owner intact. */
	KUNIT_ASSERT_EQ(test, arb_probe_report(&arb, ARB_SRC_PANEL,
					       ARB_OUTCOME_ABSENT), 0);
	KUNIT_ASSERT_EQ(test, arb_probe_report(&arb, ARB_SRC_UXD,
					       ARB_OUTCOME_SUCCESS), 0);
	KUNIT_ASSERT_EQ(test, arb_probe_get_state(&arb),
			ARB_STATE_OWNER_UXD);
	KUNIT_EXPECT_NE(test, arb_probe_report(&arb, ARB_SRC_PANEL,
					       ARB_OUTCOME_SUCCESS), 0);
	KUNIT_EXPECT_NE(test, arb_probe_report(&arb, ARB_SRC_UXD,
					       ARB_OUTCOME_DEFER), 0);
	KUNIT_EXPECT_NE(test, arb_probe_report(&arb, ARB_SRC_UXC,
					       ARB_OUTCOME_ABSENT), 0);
	KUNIT_EXPECT_EQ(test, arb_probe_get_state(&arb),
			ARB_STATE_OWNER_UXD);
	KUNIT_EXPECT_EQ(test, arb_probe_action(arb_probe_get_state(&arb)),
			ARB_ACTION_USE_HDMI);
	arb_probe_destroy(&arb);
}

static struct kunit_case arb_probe_test_cases[] = {
	KUNIT_CASE(arb_test_panel_present),
	KUNIT_CASE(arb_test_uxd_owner_rejects_uxc),
	KUNIT_CASE(arb_test_uxc_owner_after_uxd_absent),
	KUNIT_CASE(arb_test_uxd_defer_then_success),
	KUNIT_CASE(arb_test_defer_absent_sequence_to_uxc),
	KUNIT_CASE(arb_test_both_absent_no_bridge),
	KUNIT_CASE(arb_test_uxc_defer_during_uxd_probe),
	KUNIT_CASE(arb_test_invalid_events_preserve_owner),
	{}
};

static struct kunit_suite arb_probe_test_suite = {
	.name = "boot-select-arb",
	.test_cases = arb_probe_test_cases,
};
kunit_test_suite(arb_probe_test_suite);

MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Synthetic boot-time display bridge arbitration model tests");
