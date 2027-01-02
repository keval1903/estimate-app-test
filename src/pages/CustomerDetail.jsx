import React, { useState, useEffect, useRef, useCallback } from 'react';
import { useParams, useNavigate, useSearchParams } from 'react-router-dom';
import { supabase } from '../lib/supabase';
import { fetchAll } from '../lib/fetchAll.js'
import { useAuth } from '../context/AuthContext';
import { format, isValid } from 'date-fns';
import { useEnquirySubscription } from '../hooks/useEnquirySubscription';
import { CustomerAccountManager } from '../components/CustomerAccountManager';
import { usePlatform } from '../context/PlatformContext';
import { formatBillNumber } from '../lib/formatters';

const safeFormat = (dateStr, fmt) => {
  if (!dateStr) return 'N/A';
  const d = new Date(dateStr);
  return isValid(d) ? format(d, fmt) : 'Invalid Date';
};

const safeReplace = (str, regex, replacement) => {
  if (typeof str !== 'string') return String(str || '');
  return str.replace(regex, replacement);
};

const getStaffDisplayCode = (item, enq) => {
  if (!item) return '';
  if (item.prefixed_code_snapshot) return item.prefixed_code_snapshot;
  const snapPrefix = (item.customer_prefix_snapshot || enq?.customer_prefix_snapshot || '').trim().toUpperCase();
  const normBase = String(item.alternative_code_snapshot || '').replace(/\s+/g, '').toUpperCase();
  if (snapPrefix && normBase) {
    return `${snapPrefix}${normBase}`;
  }
  return item.alternative_code_snapshot || '';
};

function CustomerDetail() {
  const { id } = useParams();
  const [searchParams] = useSearchParams();
  const wantedEnquiry = searchParams.get('enquiry'); // from a notification
  const navigate = useNavigate();
  const { role } = useAuth();
  const isStaff = role === 'STAFF' || role === 'ADMIN';
  const { activePlatform } = usePlatform();
  
  const [customer, setCustomer] = useState(null);
  const [activeTab, setActiveTab] = useState(searchParams.get('tab') === 'chat' ? 'CHAT' : 'ENQUIRIES'); // ENQUIRIES, ORDERS, CHAT, ACCOUNT
  const [enquiries, setEnquiries] = useState([]);
  const [orders, setOrders] = useState([]);
  const [messages, setMessages] = useState([]);
  const [newMessage, setNewMessage] = useState('');
  const [unreadChatCount, setUnreadChatCount] = useState(0);
  const [loading, setLoading] = useState(true);
  const [chatInput, setChatInput] = useState('');
  const [replyingTo, setReplyingTo] = useState(null);
  const chatEndRef = useRef(null);

  const [proposalModalOpen, setProposalModalOpen] = useState(false);
  const [selectedEnquiry, setSelectedEnquiry] = useState(null);
  const [proposalType, setProposalType] = useState('QUANTITY_PROPOSAL');
  const [staffNote, setStaffNote] = useState('');
  const [proposalItems, setProposalItems] = useState([]);
  const [submittingProposal, setSubmittingProposal] = useState(false);

  const fetchData = async () => {
    try {
      setLoading(true);
      
      const { data: userData, error: userErr } = await supabase
        .from('code_finder_users')
        .select('*, laminea_code_groups ( id, name, is_active )')
        .eq('id', id)
        .single();
      if (userErr) throw userErr;
      setCustomer(userData);

      const { data: allEnquiries, error: eqErr } = await supabase
        .from('code_finder_enquiries')
        .select(`
          *,
          code_finder_enquiry_items(*, products:product_id_snapshot(product_name)),
          code_finder_proposals(
            *,
            code_finder_proposal_items(*)
          ),
          estimates:converted_estimate_id(bill_number, type)
        `)
        .eq('code_finder_user_id', id)
        .order('created_at', { ascending: false });
      if (eqErr) throw eqErr;

      // Group enquiries
      const activeEnqs = [];
      const confirmedOrds = [];
      
      for (const eq of allEnquiries) {
        if (['NEW', 'AWAITING_CLIENT', 'READY_TO_ORDER'].includes(eq.status)) {
          activeEnqs.push(eq);
        } else if (['ORDER_PLACED'].includes(eq.status)) {
          confirmedOrds.push(eq);
        }
        // CANCELLED status is ignored in these lists for now as per "not in Orders tab" rule
      }

      const pendingStatuses = ['NEW', 'AWAITING_CLIENT', 'READY_TO_ORDER'];
      const enquiriesWithStock = await Promise.all(
        activeEnqs.map(async eq => {
          if (!pendingStatuses.includes(eq.status)) {
            return {
              ...eq,
              resolved_items: []
            };
          }

          const { data, error } = await supabase.rpc(
            'resolve_enquiry_items',
            { p_enquiry_id: eq.id }
          );

          if (error) {
            console.error(`Could not resolve enquiry ${eq.id}:`, error);
            return {
              ...eq,
              resolved_items: [],
              stock_error: error.message
            };
          }

          let parsedData = data;
          if (typeof data === 'string') {
            try { parsedData = JSON.parse(data); } catch (e) { parsedData = []; }
          }

          return {
            ...eq,
            resolved_items: Array.isArray(parsedData) ? parsedData : []
          };
        })
      );

      setEnquiries(enquiriesWithStock);
      setOrders(confirmedOrds);

      const msgs = await fetchAll(() => supabase
        .from('code_finder_messages')
        .select('*')
        .eq('code_finder_user_id', id)
        .order('created_at', { ascending: true })
        .order('id'));
      setMessages(msgs);

      // Fetch read cursor
      const { data: authUser } = await supabase.auth.getUser();
      const { data: myRead } = await supabase
        .from('code_finder_message_reads')
        .select('last_read_message_created_at')
        .eq('staff_user_id', authUser.user?.id)
        .eq('code_finder_user_id', id)
        .single();
        
      const lastReadTime = myRead ? new Date(myRead.last_read_message_created_at).getTime() : 0;
      const unreads = msgs.filter(m => m.sender_type === 'CLIENT' && new Date(m.created_at).getTime() > lastReadTime);
      
      setUnreadChatCount(unreads.length);

      // Enquiries are now marked as read by a separate useEffect when activeTab === 'ENQUIRIES'
      
      // Mark chat as read only if currently on chat tab
      if (activeTab === 'CHAT' && unreads.length > 0) {
        const lastMsg = unreads[unreads.length - 1];
        await supabase.rpc('update_message_read_cursor', { 
          p_cf_user_id: id, 
          p_message_created_at: lastMsg.created_at, 
          p_message_id: lastMsg.id 
        });
        setUnreadChatCount(0);
      }

    } catch (err) {
      console.error(err);
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    if (id) fetchData();
  }, [id]);

  // Opened from a notification: show the right tab and move to that enquiry, once.
  const shownWantedRef = useRef(null);
  const [wantedMissing, setWantedMissing] = useState(false);
  useEffect(() => {
    if (loading || !customer || !wantedEnquiry || shownWantedRef.current === wantedEnquiry) return;
    shownWantedRef.current = wantedEnquiry;
    const isOrder = orders.some(o => o.id === wantedEnquiry);
    setWantedMissing(!isOrder && !enquiries.some(e => e.id === wantedEnquiry));
    if (isOrder) setActiveTab('ORDERS');
    setTimeout(() => document.getElementById(`enquiry-${wantedEnquiry}`)?.scrollIntoView({ block: 'start' }), 100);
  }, [loading, customer, wantedEnquiry, orders, enquiries]);
  const wantedStyle = enquiryId => ({
    scrollMarginTop: 80, ...(enquiryId === wantedEnquiry ? { outline: '3px solid var(--accent)' } : {})
  });

  const handleRealtimeUpdate = useCallback((type, payload) => {
    if (payload.new && payload.new.code_finder_user_id === id) {
      fetchData();
    }
  }, [id, activeTab]);

  useEnquirySubscription(handleRealtimeUpdate);

  useEffect(() => {
    if (activeTab === 'CHAT' && unreadChatCount > 0 && messages.length > 0) {
      const lastMsg = messages[messages.length - 1];
      supabase.rpc('update_message_read_cursor', { 
        p_cf_user_id: id, 
        p_message_created_at: lastMsg.created_at, 
        p_message_id: lastMsg.id 
      }).then(() => {
        setUnreadChatCount(0);
      });
    }
  }, [activeTab, unreadChatCount, messages, id]);

  useEffect(() => {
    if (activeTab === 'ENQUIRIES' && enquiries.length > 0) {
      enquiries.forEach((eq) => {
        supabase.rpc('mark_enquiry_read', { p_enquiry_id: eq.id }).then(({ error }) => {
          if (error) console.error(error);
        });
      });
    }
  }, [activeTab, enquiries]);

  useEffect(() => {
    if (activeTab === 'CHAT' && chatEndRef.current) {
      chatEndRef.current.scrollIntoView({ behavior: 'smooth' });
    }
  }, [messages, activeTab]);

  const sendMessage = async (e) => {
    e.preventDefault();
    if (!chatInput.trim()) return;

    try {
      const { data: { session } } = await supabase.auth.getSession();
      const { error } = await supabase.from('code_finder_messages').insert({
        code_finder_user_id: id,
        sender_auth_user_id: session.user.id,
        sender_type: 'STAFF',
        message: chatInput.trim(),
        reply_to_message_id: replyingTo ? replyingTo.id : null
      });
      if (error) throw error;
      setChatInput('');
      setReplyingTo(null);
    } catch (err) {
      alert(err.message);
    }
  };

  const handleClearChat = async () => {
    if (!window.confirm("Are you sure you want to permanently delete ALL messages in this chat?")) return;
    try {
      const { error } = await supabase.from('code_finder_messages').delete().eq('code_finder_user_id', id);
      if (error) throw error;
      setMessages([]);
    } catch (err) {
      alert("Error clearing chat: " + err.message);
    }
  };

  const handleDeleteMessage = async (msgId) => {
    if (!window.confirm("Delete this message?")) return;
    try {
      const { error } = await supabase.from('code_finder_messages').delete().eq('id', msgId);
      if (error) throw error;
      setMessages(prev => prev.filter(m => m.id !== msgId));
    } catch (err) {
      alert("Error deleting message: " + err.message);
    }
  };

  const handleUpdateStatus = async (enquiryId, newStatus) => {
    if (newStatus === 'CANCELLED' && !window.confirm("Are you sure you want to cancel this order?")) return;
    try {
      const { error } = await supabase.rpc('update_enquiry_status', { p_enquiry_id: enquiryId, p_new_status: newStatus });
      if (error) throw error;
      fetchData();
    } catch (err) {
      alert(err.message);
    }
  };

  const handleConfirmEnquiry = async (enquiryId) => {
    try {
      const { error } = await supabase.rpc('confirm_code_finder_enquiry', { p_enquiry_id: enquiryId });
      if (error) throw error;
      fetchData();
    } catch (err) {
      alert("Error confirming enquiry: " + err.message);
    }
  };

  const handleCreateEstimate = async (enq) => {
    // Navigate to CreateEstimate with prefill
    const enqWithUser = {
      ...enq,
      code_finder_users: {
        client_name: customer?.client_name,
        mobile: customer?.mobile
      }
    };
    navigate(`/${activePlatform}/estimate/new?type=ESTIMATE`, { state: { prefillEnquiry: enqWithUser, codeFinderUserId: id } });
  };

  const handleOpenProposalModal = async (enq) => {
    try {
      let workingEnquiry = enq;

      const { error: recheckError } = await supabase.rpc(
        'recheck_enquiry_stock',
        { p_enquiry_id: enq.id }
      );

      if (recheckError) throw recheckError;

      const [
        { data: updatedItems, error: itemsError },
        { data: resolvedItems, error: resolvedError }
      ] = await Promise.all([
        supabase
          .from('code_finder_enquiry_items')
          .select('*')
          .eq('enquiry_id', enq.id),
        supabase.rpc('resolve_enquiry_items', {
          p_enquiry_id: enq.id
        })
      ]);

      if (itemsError) throw itemsError;
      if (resolvedError) throw resolvedError;

      let parsedResolvedItems = resolvedItems;
      if (typeof resolvedItems === 'string') {
        try { parsedResolvedItems = JSON.parse(resolvedItems); } catch (e) { parsedResolvedItems = []; }
      }

      const safeResolvedItems = Array.isArray(parsedResolvedItems) ? parsedResolvedItems : [];

      setSelectedEnquiry(workingEnquiry);
      setProposalType('QUANTITY_PROPOSAL');
      setStaffNote('');

      setProposalItems(
        (updatedItems || []).map(item => {
          const resolved = safeResolvedItems.find(
            r => r.enquiry_item_id === item.id
          );

          return {
            enquiry_item_id: item.id,
            original_code: resolved?.prefixed_code_snapshot || getStaffDisplayCode(item, workingEnquiry),
            original_qty: item.requested_quantity,
            proposed_quantity:
              resolved?.agreed_quantity ??
              item.requested_quantity,
            item_note: '',
            availability_status: item.availability_status,
            current_stock: resolved?.current_stock ?? null,
            current_has_stock: resolved?.current_has_stock ?? false,
            is_mapped: resolved?.is_mapped ?? false,
            is_disabled: resolved?.is_disabled ?? false
          };
        })
      );

      setProposalModalOpen(true);
      fetchData();
    } catch (err) {
      fetchData();
      alert(`Error checking stock: ${err.message}`);
    }
  };

  const handleSubmitProposal = async (e) => {
    e.preventDefault();
    setSubmittingProposal(true);
    try {
      const payload = {
        p_enquiry_id: selectedEnquiry.id,
        p_type: proposalType,
        p_staff_note: staffNote.trim() || null,
        p_items: proposalItems.map(p => ({
           enquiry_item_id: p.enquiry_item_id,
           proposed_quantity: Number(p.proposed_quantity),
           item_note: p.item_note.trim() || null,
           availability_status: p.availability_status
        }))
      };
      
      const { error } = await supabase.rpc('submit_proposal', payload);
      if (error) throw error;
      
      setProposalModalOpen(false);
      fetchData();
    } catch (err) {
      alert("Failed to submit proposal: " + err.message);
    } finally {
      setSubmittingProposal(false);
    }
  };

  if (!isStaff) return <div style={{ padding: '2rem', textAlign: 'center', color: 'red' }}>Unauthorized</div>;
  if (loading && !customer) return <div style={{ padding: '2rem', textAlign: 'center' }}>Loading...</div>;
  if (!customer) return <div style={{ padding: '2rem', textAlign: 'center', color: 'var(--text-muted)' }}>Customer not found</div>;

  return (
    <div className="app-container">
      {proposalModalOpen && selectedEnquiry && (
        <div style={{ position: 'fixed', top: 0, left: 0, right: 0, bottom: 0, background: 'rgba(0,0,0,0.5)', zIndex: 1000, display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
          <div className="card" style={{ width: '100%', maxWidth: '600px', margin: '20px', maxHeight: '90vh', overflowY: 'auto' }}>
            <h3 style={{ fontSize: '18px', fontWeight: 'bold', marginBottom: '16px' }}>Propose Changes - Enquiry #{selectedEnquiry.enquiry_number}</h3>
            <form onSubmit={handleSubmitProposal}>
              <div className="field">
                <label>Proposal Type</label>
                <select value={proposalType} onChange={e => setProposalType(e.target.value)} className="input">
                  <option value="QUANTITY_PROPOSAL">Quantity Proposal</option>
                  <option value="CLARIFICATION">Clarification (No Quantity Change)</option>
                </select>
              </div>
              
              <div className="field">
                <label>Staff Note to Customer</label>
                <textarea value={staffNote} onChange={e => setStaffNote(e.target.value)} className="input" rows="3" placeholder="Explain the changes or ask for clarification..." />
              </div>

              <div style={{ marginTop: '16px', marginBottom: '16px' }}>
                <h4 style={{ fontSize: '14px', marginBottom: '8px' }}>Items</h4>
                <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: '14px' }}>
                  <thead>
                    <tr style={{ borderBottom: '2px solid var(--border-light)', textAlign: 'left' }}>
                      <th style={{ padding: '8px' }}>Code</th>
                      <th style={{ padding: '8px', textAlign: 'center' }}>Req Qty</th>
                      <th style={{ padding: '8px', textAlign: 'center' }}>Live Stock</th>
                      <th style={{ padding: '8px' }}>Status</th>
                      <th style={{ padding: '8px', width: '80px' }}>Prop Qty</th>
                      <th style={{ padding: '8px' }}>Item Note</th>
                    </tr>
                  </thead>
                  <tbody>
                    {proposalItems.map((item, idx) => {
                      const requiredQuantity = Number(item.proposed_quantity || 0);
                      const stockNumber = Number(item.current_stock);
                      const hasLiveStock = item.is_mapped && !item.is_disabled && item.current_has_stock === true && Number.isFinite(stockNumber);
                      const hasShortage = hasLiveStock && stockNumber < requiredQuantity;

                      return (
                      <tr key={item.enquiry_item_id} style={{ borderBottom: '1px solid #eee' }}>
                        <td style={{ padding: '8px', fontFamily: 'monospace' }}>{item.original_code}</td>
                        <td style={{ padding: '8px', textAlign: 'center' }}>{item.original_qty}</td>
                        <td style={{ padding: '8px', textAlign: 'center', color: hasShortage ? '#dc2626' : 'inherit', fontWeight: hasShortage ? 'bold' : 'normal' }}>
                          {!item.is_mapped || item.is_disabled
                            ? 'Mapping unavailable'
                            : item.current_has_stock !== true
                              ? 'Not tracked'
                              : stockNumber}
                        </td>
                        <td style={{ padding: '8px' }}>
                          <span style={{ 
                            padding: '2px 6px', fontSize: '11px', borderRadius: '4px', fontWeight: 'bold',
                            background: item.availability_status === 'AVAILABLE' ? '#dcfce7' : item.availability_status === 'CODE_NOT_FOUND' ? '#fee2e2' : '#fef3c7',
                            color: item.availability_status === 'AVAILABLE' ? '#166534' : item.availability_status === 'CODE_NOT_FOUND' ? '#991b1b' : '#92400e'
                           }}>
                            {safeReplace(item.availability_status, /_/g, ' ')}
                          </span>
                        </td>
                        <td style={{ padding: '8px' }}>
                          <input 
                            type="number" 
                            min="0" 
                            value={item.proposed_quantity} 
                            onChange={(e) => {
                              const newItems = [...proposalItems];
                              newItems[idx].proposed_quantity = e.target.value;
                              setProposalItems(newItems);
                            }}
                            style={{ width: '100%', padding: '4px' }} 
                            className="input" 
                          />
                        </td>
                        <td style={{ padding: '8px' }}>
                          <input 
                            type="text" 
                            value={item.item_note} 
                            onChange={(e) => {
                              const newItems = [...proposalItems];
                              newItems[idx].item_note = e.target.value;
                              setProposalItems(newItems);
                            }}
                            placeholder="Optional"
                            style={{ width: '100%', padding: '4px' }} 
                            className="input" 
                          />
                        </td>
                      </tr>
                      );
                    })}
                  </tbody>
                </table>
              </div>

              <div style={{ display: 'flex', gap: '8px', marginTop: '16px' }}>
                <button type="submit" disabled={submittingProposal} className="btn btn-primary" style={{ flex: 1 }}>{submittingProposal ? 'Submitting...' : 'Submit Proposal'}</button>
                <button type="button" onClick={() => setProposalModalOpen(false)} className="btn btn-secondary" style={{ flex: 1 }}>Cancel</button>
              </div>
            </form>
          </div>
        </div>
      )}

      <div className="top-nav" style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: 8 }}>
        <span className="nav-title" style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
          <button onClick={() => navigate(`/${activePlatform}/customer-enquiries`)} style={{ background: 'none', border: 'none', color: '#fff', fontSize: '20px', cursor: 'pointer' }}>←</button>
          {customer.client_name}
        </span>
        <div style={{ display: 'flex', alignItems: 'center', gap: 8, flexWrap: 'wrap' }}>
          <span style={{ fontSize: '12px', padding: '2px 8px', background: 'rgba(255,255,255,0.2)', borderRadius: '4px', fontWeight: 600 }}>
            Group: {customer.laminea_code_groups?.name || 'Unassigned'}
          </span>
          <span style={{ fontSize: '12px', padding: '2px 8px', background: 'rgba(255,255,255,0.2)', borderRadius: '4px', fontWeight: 700, fontFamily: 'monospace' }}>
            Prefix: {customer.customer_prefix || 'Not Set'}
          </span>
          <span style={{ fontSize: '14px', opacity: 0.85 }}>@{customer.username}</span>
        </div>
      </div>

      <div className="page">
        <div style={{ display: 'flex', borderBottom: '2px solid var(--accent)', marginBottom: '16px' }}>
          <button style={{ flex: 1, padding: '12px', border: 'none', cursor: 'pointer', borderRadius: '8px 8px 0 0', background: activeTab === 'ENQUIRIES' ? 'var(--accent)' : 'transparent', fontWeight: activeTab === 'ENQUIRIES' ? 'bold' : 'normal', color: activeTab === 'ENQUIRIES' ? '#fff' : 'var(--text-muted)' }} onClick={() => setActiveTab('ENQUIRIES')}>
            Enquiries ({enquiries.length})
          </button>
          <button style={{ flex: 1, padding: '12px', border: 'none', cursor: 'pointer', borderRadius: '8px 8px 0 0', background: activeTab === 'ORDERS' ? 'var(--accent)' : 'transparent', fontWeight: activeTab === 'ORDERS' ? 'bold' : 'normal', color: activeTab === 'ORDERS' ? '#fff' : 'var(--text-muted)' }} onClick={() => setActiveTab('ORDERS')}>
            Orders ({orders.length})
          </button>
          <button style={{ flex: 1, padding: '12px', border: 'none', cursor: 'pointer', borderRadius: '8px 8px 0 0', background: activeTab === 'CHAT' ? 'var(--accent)' : 'transparent', fontWeight: activeTab === 'CHAT' ? 'bold' : 'normal', color: activeTab === 'CHAT' ? '#fff' : 'var(--text-muted)' }} onClick={() => setActiveTab('CHAT')}>
            Chat {unreadChatCount > 0 && <span style={{ background: '#ef4444', color: '#fff', borderRadius: '12px', padding: '2px 6px', fontSize: '11px', marginLeft: '4px' }}>{unreadChatCount}</span>}
          </button>
          {isStaff && (
            <button style={{ flex: 1, padding: '12px', border: 'none', cursor: 'pointer', borderRadius: '8px 8px 0 0', background: activeTab === 'ACCOUNT' ? 'var(--accent)' : 'transparent', fontWeight: activeTab === 'ACCOUNT' ? 'bold' : 'normal', color: activeTab === 'ACCOUNT' ? '#fff' : 'var(--text-muted)' }} onClick={() => setActiveTab('ACCOUNT')}>
              Account
            </button>
          )}
        </div>

        <div>
          {wantedMissing && activeTab !== 'CHAT' && (
            <div style={{ padding: '10px 12px', marginBottom: 12, borderRadius: 8, background: '#fffbeb', color: '#b45309', fontSize: 14 }}>
              That enquiry is no longer in the list. It may have been cancelled.
            </div>
          )}
          {activeTab === 'ENQUIRIES' && (
            <div>
              {enquiries.map(enq => (
                <div key={enq.id} id={`enquiry-${enq.id}`} className="card" style={wantedStyle(enq.id)}>
                  <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start', marginBottom: '12px', flexWrap: 'wrap', gap: '8px' }}>
                    <div>
                      <div style={{ fontWeight: 'bold', fontSize: '18px' }}>Enquiry #{enq.enquiry_number}</div>
                      <div style={{ fontSize: '13px', color: 'var(--text-muted)', whiteSpace: 'nowrap' }}>
                        {safeFormat(enq.created_at, 'MMM d, yyyy h:mm a')}
                        {enq.ordered_by && <span style={{ marginLeft: '8px' }}>&bull; By: {enq.ordered_by}</span>}
                        {enq.code_group_name_snapshot && (
                          <span style={{ marginLeft: '8px', fontSize: '11px', padding: '1px 6px', background: '#eff6ff', color: '#1d4ed8', borderRadius: '4px', fontWeight: 600 }}>
                            {enq.code_group_name_snapshot}
                          </span>
                        )}
                      </div>
                    </div>
                    <div style={{ display: 'flex', alignItems: 'center', gap: '8px', flexWrap: 'wrap' }}>
                      <span style={{ padding: '2px 8px', fontSize: '12px', fontWeight: 'bold', background: '#fef3c7', color: '#92400e', borderRadius: '12px', whiteSpace: 'nowrap' }}>
                        {safeReplace(enq.status, /_/g, ' ')}
                      </span>
                      {enq.status === 'READY_TO_ORDER' && (
                         <>
                           <span style={{ fontSize: '12px', fontStyle: 'italic', color: 'var(--text-muted)' }}>Confirmed &mdash; Waiting for Customer</span>
                           <button onClick={() => handleOpenProposalModal(enq)} className="btn btn-secondary btn-sm" style={{ fontSize: '11px', padding: '6px 10px' }}>Propose Changes</button>
                         </>
                      )}
                      {enq.status === 'AWAITING_CLIENT' && (
                         <button onClick={() => handleOpenProposalModal(enq)} className="btn btn-secondary btn-sm" style={{ fontSize: '11px', padding: '6px 10px' }}>Edit Proposal</button>
                      )}
                      {enq.status === 'NEW' && (
                         <>
                           <button onClick={() => handleConfirmEnquiry(enq.id)} className="btn btn-sm" style={{ background: '#16a34a', color: '#fff', fontSize: '11px', padding: '6px 10px' }}>Confirm</button>
                           <button onClick={() => handleOpenProposalModal(enq)} className="btn btn-secondary btn-sm" style={{ fontSize: '11px', padding: '6px 10px' }}>Propose Changes</button>
                         </>
                      )}
                    </div>
                  </div>
                  
                  {enq.client_note && (
                    <div style={{ background: '#f9f9f9', padding: '12px', borderRadius: '4px', borderLeft: '4px solid var(--border-light)', marginBottom: '16px', fontSize: '14px' }}>
                      <strong>Customer Note:</strong><br/>
                      {enq.client_note}
                    </div>
                  )}

                  <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: '14px' }}>
                    <thead>
                      <tr style={{ borderBottom: '2px solid var(--border-light)', textAlign: 'left' }}>
                        <th style={{ padding: '8px' }}>Code</th>
                        <th style={{ padding: '8px', textAlign: 'center' }}>Req Qty</th>
                        <th style={{ padding: '8px', textAlign: 'center' }}>Live Stock</th>
                        <th style={{ padding: '8px' }}>Status</th>
                      </tr>
                    </thead>
                    <tbody>
                      {enq.code_finder_enquiry_items?.map(item => {
                        const resolved = enq.resolved_items?.find(
                          r => r.enquiry_item_id === item.id
                        );

                        const requiredQuantity = Number(
                          resolved?.agreed_quantity ??
                          item.requested_quantity ??
                          0
                        );

                        const stockNumber = Number(resolved?.current_stock);

                        const hasLiveStock =
                          resolved?.is_mapped &&
                          !resolved?.is_disabled &&
                          resolved?.current_has_stock === true &&
                          Number.isFinite(stockNumber);

                        const hasShortage =
                          hasLiveStock &&
                          stockNumber < requiredQuantity;

                        const staffDisplayCode = resolved?.prefixed_code_snapshot || getStaffDisplayCode(item, enq);

                        return (
                          <tr key={item.id} style={{ borderBottom: '1px solid #eee' }}>
                            <td style={{ padding: '8px', fontFamily: 'monospace' }}>
                              <div style={{ fontWeight: '600' }}>{staffDisplayCode}</div>
                              {resolved?.current_product_name && (
                                <div style={{ fontSize: '11px', color: 'var(--text-muted)', fontFamily: 'var(--sans)', marginTop: '2px', whiteSpace: 'nowrap' }}>
                                  ↳ {resolved.current_product_name}
                                </div>
                              )}
                            </td>
                            <td style={{ padding: '8px', textAlign: 'center' }}>
                              {item.requested_quantity}
                              {requiredQuantity !== Number(item.requested_quantity) && (
                                <div style={{ fontSize: '12px', color: '#16a34a', fontWeight: 'bold' }}>
                                  Agreed: {requiredQuantity}
                                </div>
                              )}
                            </td>
                            <td style={{ padding: '8px', textAlign: 'center', color: hasShortage ? '#dc2626' : 'inherit', fontWeight: hasShortage ? 'bold' : 'normal' }}>
                              {!resolved
                                ? 'Unable to load'
                                : !resolved.is_mapped || resolved.is_disabled
                                  ? 'Mapping unavailable'
                                  : resolved.current_has_stock !== true
                                    ? 'Not tracked'
                                    : stockNumber}
                            </td>
                            <td style={{ padding: '8px' }}>
                              <span style={{ 
                                padding: '2px 6px', fontSize: '11px', borderRadius: '4px', fontWeight: 'bold',
                                background: item.availability_status === 'AVAILABLE' ? '#dcfce7' : item.availability_status === 'CODE_NOT_FOUND' ? '#fee2e2' : '#fef3c7',
                                color: item.availability_status === 'AVAILABLE' ? '#166534' : item.availability_status === 'CODE_NOT_FOUND' ? '#991b1b' : '#92400e'
                               }}>
                                {item.availability_status ? safeReplace(item.availability_status, /_/g, ' ') : 'PENDING CHECK'}
                              </span>
                            </td>
                          </tr>
                        );
                      })}
                    </tbody>
                  </table>
                </div>
              ))}
              {enquiries.length === 0 && <p style={{ textAlign: 'center', color: 'var(--text-muted)', padding: '30px' }}>No pending enquiries.</p>}
            </div>
          )}

          {activeTab === 'ORDERS' && (
            <div>
              {orders.map(ord => (
                <div key={ord.id} id={`enquiry-${ord.id}`} className="card" style={wantedStyle(ord.id)}>
                  <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start', marginBottom: '12px' }}>
                    <div>
                      <div style={{ fontWeight: 'bold', fontSize: '18px' }}>Order #{ord.enquiry_number}</div>
                      <div style={{ fontSize: '13px', color: 'var(--text-muted)' }}>
                        Confirmed on {safeFormat(ord.confirmed_at || ord.updated_at || ord.created_at, 'MMM d, yyyy h:mm a')}
                        {ord.ordered_by && <span style={{ marginLeft: '8px' }}>&bull; By: {ord.ordered_by}</span>}
                        {ord.code_group_name_snapshot && (
                          <span style={{ marginLeft: '8px', fontSize: '11px', padding: '1px 6px', background: '#eff6ff', color: '#1d4ed8', borderRadius: '4px', fontWeight: 600 }}>
                            {ord.code_group_name_snapshot}
                          </span>
                        )}
                      </div>
                    </div>
                    <div style={{ display: 'flex', flexDirection: 'column', alignItems: 'flex-end', gap: '8px' }}>
                      <span style={{ padding: '2px 8px', fontSize: '12px', fontWeight: 'bold', background: '#dcfce7', color: '#166534', borderRadius: '12px' }}>
                        {safeReplace(ord.status, /_/g, ' ')}
                      </span>
                      {ord.converted_estimate_id ? (
                        <span style={{ fontSize: '13px', color: 'var(--text-muted)', fontWeight: 'bold' }}>
                          Linked: {ord.estimates?.type === 'QUOTATION' ? 'Quotation' : ord.estimates?.type === 'ESTIMATE' ? 'Estimate' : 'Document'} #{formatBillNumber(ord.estimates?.bill_number)}
                        </span>
                      ) : customer?.laminea_client_id ? (
                        <button onClick={() => handleCreateEstimate(ord)} className="btn btn-primary btn-sm">
                          Create Estimate
                        </button>
                      ) : (
                        <div style={{ display: 'flex', flexDirection: 'column', alignItems: 'flex-end', gap: '4px' }}>
                          <button disabled className="btn btn-primary btn-sm" style={{ opacity: 0.5, cursor: 'not-allowed' }}>
                            Create Estimate
                          </button>
                          <span style={{ fontSize: '11px', color: '#b91c1c', maxWidth: '200px', textAlign: 'right', background: '#fee2e2', padding: '4px 6px', borderRadius: '4px' }}>
                            Link this Code Finder customer to a Laminea client before creating an estimate.
                          </span>
                        </div>
                      )}
                      {ord.status === 'ORDER_PLACED' && (
                         <button onClick={() => handleUpdateStatus(ord.id, 'CANCELLED')} style={{ background: 'none', border: 'none', color: 'var(--danger)', fontSize: '12px', cursor: 'pointer', textDecoration: 'underline' }}>Cancel Order</button>
                      )}
                    </div>
                  </div>
                  
                  <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: '14px' }}>
                    <thead>
                      <tr style={{ borderBottom: '2px solid var(--border-light)', textAlign: 'left' }}>
                        <th style={{ padding: '8px' }}>Code</th>
                        <th style={{ padding: '8px' }}>Qty</th>
                      </tr>
                    </thead>
                    <tbody>
                      {ord.code_finder_enquiry_items?.map(item => {
                        let displayQty = item.requested_quantity;
                        const acceptedProposal = ord.code_finder_proposals?.find(p => p.response === 'ACCEPTED' && !p.superseded_at);
                        if (acceptedProposal) {
                          const pItem = acceptedProposal.code_finder_proposal_items?.find(pi => pi.enquiry_item_id === item.id);
                          if (pItem) displayQty = pItem.proposed_quantity;
                        }
                        const staffDisplayCode = getStaffDisplayCode(item, ord);
                        return (
                          <tr key={item.id} style={{ borderBottom: '1px solid #eee' }}>
                            <td style={{ padding: '8px', fontFamily: 'monospace' }}>
                              <div style={{ fontWeight: '600' }}>{staffDisplayCode}</div>
                              {item.products?.product_name && (
                                <div style={{ fontSize: '11px', color: 'var(--text-muted)', fontFamily: 'var(--sans)', marginTop: '2px', whiteSpace: 'nowrap' }}>
                                  ↳ {item.products.product_name}
                                </div>
                              )}
                            </td>
                            <td style={{ padding: '8px' }}>{displayQty}</td>
                          </tr>
                        );
                      })}
                    </tbody>
                  </table>
                </div>
              ))}
              {orders.length === 0 && <p style={{ textAlign: 'center', color: 'var(--text-muted)', padding: '30px' }}>No confirmed orders.</p>}
            </div>
          )}

          {activeTab === 'CHAT' && (
            <div className="card" style={{ display: 'flex', flexDirection: 'column', height: '60vh', padding: 0, overflow: 'hidden' }}>
              <div style={{ padding: '8px 16px', borderBottom: '1px solid var(--border-light)', display: 'flex', justifyContent: 'flex-end', background: '#f9f9f9' }}>
                <button onClick={handleClearChat} className="btn btn-sm btn-danger" style={{ fontSize: '12px' }}>
                  Clear Chat
                </button>
              </div>
              <div style={{ flex: 1, overflowY: 'auto', padding: '16px', display: 'flex', flexDirection: 'column', gap: '12px' }}>
                {messages.map((msg, i) => {
                  const isStaffMsg = msg.sender_type === 'STAFF' || msg.sender_type === 'SYSTEM';
                  const repliedToMsg = msg.reply_to_message_id ? messages.find(m => m.id === msg.reply_to_message_id) : null;
                  
                  return (
                    <div key={msg.id || i} style={{ display: 'flex', justifyContent: isStaffMsg ? 'flex-end' : 'flex-start', alignItems: 'center', gap: '8px' }}>
                      {!isStaffMsg && (
                        <div style={{ display: 'flex', flexDirection: 'column', gap: '4px' }}>
                          <button onClick={() => handleDeleteMessage(msg.id)} style={{ background: 'none', border: 'none', color: '#ef4444', cursor: 'pointer', fontSize: '18px', opacity: 0.5, padding: '0 4px' }} title="Delete Message">×</button>
                          <button onClick={() => setReplyingTo(msg)} style={{ background: 'none', border: 'none', color: 'var(--accent)', cursor: 'pointer', fontSize: '14px', opacity: 0.7, padding: '0 4px' }} title="Reply">↰</button>
                        </div>
                      )}
                      <div style={{ 
                        maxWidth: '75%', padding: '10px 14px', borderRadius: '8px',
                        background: msg.sender_type === 'SYSTEM' ? '#f0f0f0' : msg.sender_type === 'STAFF' ? 'var(--accent)' : '#e5e5e5',
                        color: msg.sender_type === 'SYSTEM' ? '#555' : msg.sender_type === 'STAFF' ? '#fff' : '#000',
                        fontStyle: msg.sender_type === 'SYSTEM' ? 'italic' : 'normal',
                        fontSize: '14px', whiteSpace: 'pre-wrap',
                        display: 'flex', flexDirection: 'column'
                      }}>
                        {repliedToMsg && (
                          <div style={{ 
                            background: 'rgba(0,0,0,0.1)', padding: '6px 8px', borderRadius: '4px', marginBottom: '6px', 
                            borderLeft: `3px solid ${isStaffMsg ? '#fff' : 'var(--accent)'}`,
                            fontSize: '12px', opacity: 0.9,
                            overflow: 'hidden', textOverflow: 'ellipsis', display: '-webkit-box', WebkitLineClamp: 2, WebkitBoxOrient: 'vertical'
                          }}>
                            <strong>{repliedToMsg.sender_type === 'CLIENT' ? customer?.client_name || 'Client' : 'Staff'}</strong><br/>
                            {repliedToMsg.message}
                          </div>
                        )}
                        {msg.message}
                        <div style={{ fontSize: '11px', marginTop: '4px', opacity: 0.8, textAlign: 'right' }}>
                          {safeFormat(msg.created_at, 'MMM d, h:mm a')}
                        </div>
                      </div>
                      {isStaffMsg && (
                        <div style={{ display: 'flex', flexDirection: 'column', gap: '4px' }}>
                          <button onClick={() => handleDeleteMessage(msg.id)} style={{ background: 'none', border: 'none', color: '#ef4444', cursor: 'pointer', fontSize: '18px', opacity: 0.5, padding: '0 4px' }} title="Delete Message">×</button>
                          <button onClick={() => setReplyingTo(msg)} style={{ background: 'none', border: 'none', color: 'var(--accent)', cursor: 'pointer', fontSize: '14px', opacity: 0.7, padding: '0 4px' }} title="Reply">↰</button>
                        </div>
                      )}
                    </div>
                  );
                })}
                <div ref={chatEndRef} />
              </div>
              <div style={{ padding: '16px', borderTop: '1px solid var(--border-light)', background: '#fff' }}>
                {replyingTo && (
                  <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', background: '#f1f5f9', padding: '8px 12px', borderRadius: '4px', marginBottom: '8px', borderLeft: '3px solid var(--accent)' }}>
                    <div style={{ fontSize: '12px', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                      <strong>Replying to {replyingTo.sender_type === 'CLIENT' ? customer?.client_name || 'Client' : 'Staff'}:</strong> {replyingTo.message}
                    </div>
                    <button onClick={() => setReplyingTo(null)} style={{ background: 'none', border: 'none', cursor: 'pointer', color: '#ef4444', fontSize: '16px', padding: '0 4px' }}>×</button>
                  </div>
                )}
                <form onSubmit={sendMessage} style={{ display: 'flex', gap: '8px' }}>
                  <input
                    type="text"
                    value={chatInput}
                    onChange={(e) => setChatInput(e.target.value)}
                    placeholder="Type a message..."
                    className="input"
                    style={{ flex: 1, padding: '10px', borderRadius: '4px', border: '1px solid var(--border-light)' }}
                  />
                  <button type="submit" disabled={!chatInput.trim()} className="btn btn-primary" style={{ padding: '0 20px' }}>
                    Send
                  </button>
                </form>
              </div>
            </div>
          )}

          {activeTab === 'ACCOUNT' && isStaff && (
            <div className="card">
              <CustomerAccountManager customer={customer} onUpdate={fetchData} />
            </div>
          )}
        </div>
      </div>
    </div>
  );
}

class ErrorBoundary extends React.Component {
  constructor(props) {
    super(props);
    this.state = { hasError: false, error: null, errorInfo: null };
  }
  static getDerivedStateFromError(error) {
    return { hasError: true, error };
  }
  componentDidCatch(error, errorInfo) {
    console.error("Uncaught error:", error, errorInfo);
    this.setState({ errorInfo });
  }
  render() {
    if (this.state.hasError) {
      return (
        <div style={{ padding: '2rem', color: 'red', background: '#fee2e2', borderRadius: '8px', margin: '20px', fontFamily: 'monospace' }}>
          <h2>React Crash in CustomerDetail.jsx</h2>
          <details style={{ whiteSpace: 'pre-wrap', marginTop: '10px' }} open>
            <summary style={{ fontWeight: 'bold', cursor: 'pointer' }}>Error Details (Please take a screenshot of this)</summary>
            <br />
            <strong>{this.state.error && this.state.error.toString()}</strong>
            <br /><br />
            {this.state.errorInfo && this.state.errorInfo.componentStack}
          </details>
        </div>
      );
    }
    return this.props.children;
  }
}

export default function CustomerDetailWrapper(props) {
  return (
    <ErrorBoundary>
      <CustomerDetail {...props} />
    </ErrorBoundary>
  );
}
