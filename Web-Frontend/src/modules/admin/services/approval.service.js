import apiClient from '../../../api/apiClient';

export const approvalService = {
    // Fetch & Aggregate pending/approved/rejected items
    getApprovals: async (statusTab) => {
        try {
            let mappedStatus = statusTab ? statusTab.toUpperCase() : '';
            if (mappedStatus === 'PENDING') mappedStatus = 'PENDING_APPROVAL';

            const queryParam = mappedStatus ? `?status=${mappedStatus}` : '';

            // Fetch from budget, timeline, and purchase order routes concurrently
            const [budgetsRes, timelinesRes, posRes] = await Promise.allSettled([
                apiClient.get(`/budgets${queryParam}`),
                apiClient.get(`/timelines${queryParam}`),
                apiClient.get(
                    mappedStatus === 'PENDING_APPROVAL'
                        ? '/purchase-orders/approvals/pending'
                        : `/purchase-orders${queryParam}`
                )
            ]);

            let aggregatedList = [];

            // Parse Budgets
            if (budgetsRes.status === 'fulfilled' && budgetsRes.value.data) {
                const budgets = budgetsRes.value.data.data || budgetsRes.value.data || [];
                aggregatedList.push(...budgets.map(b => ({
                    ...b,
                    approvalType: 'Budget',
                    displayId: `BUD-${b._id?.substring(0, 6).toUpperCase() || b.id?.substring(0, 6).toUpperCase() || 'TEMP'}`,
                    submitterName: b.createdBy?.name || b.submittedBy || 'Manager',
                    displayDate: b.createdAt
                })));
            }

            // Parse Timelines
            if (timelinesRes.status === 'fulfilled' && timelinesRes.value.data) {
                const timelines = timelinesRes.value.data.data || timelinesRes.value.data || [];
                aggregatedList.push(...timelines.map(t => ({
                    ...t,
                    approvalType: 'Timeline',
                    displayId: `TML-${t._id?.substring(0, 6).toUpperCase() || t.id?.substring(0, 6).toUpperCase() || 'TEMP'}`,
                    submitterName: t.createdBy?.name || t.submittedBy || 'Manager',
                    displayDate: t.createdAt
                })));
            }

            // Parse Purchase Orders
            if (posRes.status === 'fulfilled' && posRes.value.data) {
                const pos = posRes.value.data.data || posRes.value.data || [];
                aggregatedList.push(...pos.map(po => ({
                    ...po,
                    approvalType: 'PO',
                    displayId: po.poNumber || `PO-${po.id?.substring(0, 6).toUpperCase() || 'TEMP'}`,
                    submitterName: `${po.supplierName || 'Vendor'} • ₹${Number(po.totalAmount || 0).toLocaleString('en-IN')}`,
                    displayDate: po.requestedAt || po.createdAt
                })));
            }

            // Sort newest first
            return aggregatedList.sort((a, b) => new Date(b.displayDate) - new Date(a.displayDate));

        } catch (error) {
            console.error("Error fetching aggregated approvals:", error);
            throw error;
        }
    },

    // Process Approval/Rejection based on item type
    updateStatus: async (type, id, status, remarks) => {
        try {
            let endpoint = '';
            let payload = {};

            const normalizedType = type.charAt(0).toUpperCase() + type.slice(1).toLowerCase();

            if (normalizedType === 'Po') {
                const isApproved = status.toUpperCase() === 'APPROVED';
                const poEndpoint = isApproved
                    ? `/purchase-orders/approvals/${id}/approve`
                    : `/purchase-orders/approvals/${id}/reject`;
                const poPayload = isApproved
                    ? (remarks ? { approvalNotes: remarks } : {})
                    : { rejectionReason: remarks || 'Rejected by approver' };
                const response = await apiClient.post(poEndpoint, poPayload);
                return response.data;
            }

            if (normalizedType === 'Budget') {
                endpoint = `/budgets/${id}/status`;
                payload = { status: status.toUpperCase(), remarks };
            } else if (normalizedType === 'Timeline') {
                endpoint = `/timelines/${id}/status`;
                payload = { status: status.toUpperCase(), comments: remarks }; 
            }

            const response = await apiClient.patch(endpoint, payload);
            return response.data;
        } catch (error) {
            console.error(`Error updating ${type} status:`, error);
            throw error;
        }
    }
};
