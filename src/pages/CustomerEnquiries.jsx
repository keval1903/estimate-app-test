import React, { useState, useEffect, useCallback } from 'react';
import { useNavigate } from 'react-router-dom';
import { supabase } from '../lib/supabase';
import { fetchAll } from '../lib/fetchAll.js'
import { rankByMatch } from '../lib/searchUtils';
import { useAuth } from '../context/AuthContext';
import { format } from 'date-fns';
import { useEnquirySubscription } from '../hooks/useEnquirySubscription';
import { usePushNotifications } from '../hooks/usePushNotifications';
import { usePlatform } from '../context/PlatformContext';

export default function CustomerEnquiries() {
  const [activeTab, setActiveTab] = useState('PENDING'); // PENDING, CUSTOMERS
  const [enquiries, setEnquiries] = useState([]);
  const [customers, setCustomers] = useState([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(null);
  const [searchTerm, setSearchTerm] = useState('');
  const [page, setPage] = useState(1);
  const itemsPerPage = 20;
  
  const navigate = useNavigate();
  const { role } = useAuth();
  const isStaff = role === 'STAFF' || role === 'ADMIN';
  const { activePlatform } = usePlatform();
  const { isSupported, isSubscribed, subscribe, unsubscribe, loading: pushLoading } = usePushNotifications();

  const fetchPending = async () => {
    try {
      setLoading(true);
      const { data, error: err } = await supabase
        .from('code_finder_enquiries')
        .select(`
          id, enquiry_number, code_finder_user_id, status, created_at,
          code_finder_users ( id, client_name ),
          code_finder_enquiry_items ( id ),
          code_finder_enquiry_reads ( staff_user_id, read_at )
        `)
        .in('status', ['NEW', 'AWAITING_CLIENT', 'READY_TO_ORDER'])
        .order('created_at', { ascending: false });

      if (err) throw err;
      
      const userId = (await supabase.auth.getUser()).data.user?.id;
      
      const formatted = data.map(e => {
        const myRead = e.code_finder_enquiry_reads?.find(r => r.staff_user_id === userId);
        return {
          ...e,
          isUnread: !myRead || new Date(myRead.read_at) < new Date(e.created_at)
        };
      }).sort((a, b) => {
        if (a.isUnread && !b.isUnread) return -1;
        if (!a.isUnread && b.isUnread) return 1;
        return new Date(b.created_at).getTime() - new Date(a.created_at).getTime();
      });
      setEnquiries(formatted);
    } catch (err) {
      setError(err.message);
    } finally {
      setLoading(false);
    }
  };

  const [codeGroups, setCodeGroups] = useState([]);

  const fetchCodeGroups = useCallback(async () => {
    try {
      const { data, error: grpErr } = await supabase
        .from('laminea_code_groups')
        .select('id, name, is_active')
        .order('name', { ascending: true });
      if (!grpErr && data) {
        setCodeGroups(data);
      }
    } catch (err) {
      console.error('Error loading code groups:', err);
    }
  }, []);

  useEffect(() => {
    fetchCodeGroups();
  }, [fetchCodeGroups]);

  const fetchCustomers = async () => {
    try {
      setLoading(true);
      const { data, error: err } = await supabase
        .from('code_finder_users')
        .select(`
          id, client_name, contact_person, username, mobile, is_active, last_login_at,
          code_group_id, customer_prefix,
          laminea_code_groups ( id, name, is_active ),
          code_finder_enquiries ( id, status, created_at ),
          code_finder_messages ( id, created_at, sender_type ),
          code_finder_message_reads ( staff_user_id, last_read_message_created_at )
        `);

      if (err) throw err;
      
      const userId = (await supabase.auth.getUser()).data.user?.id;

      const formatted = data.map(c => {
        const pendingCount = c.code_finder_enquiries?.filter(e => ['NEW', 'AWAITING_CLIENT', 'READY_TO_ORDER'].includes(e.status)).length || 0;
        const myRead = c.code_finder_message_reads?.find(r => r.staff_user_id === userId);
        
        const latestMsg = c.code_finder_messages?.sort((a,b) => new Date(b.created_at) - new Date(a.created_at))[0];
        const latestIncomingMsg = c.code_finder_messages?.filter(m => m.sender_type === 'CLIENT').sort((a,b) => new Date(b.created_at) - new Date(a.created_at))[0];

        const latestMsgDate = latestMsg ? new Date(latestMsg.created_at).getTime() : 0;
        const hasUnreadChat = latestIncomingMsg && (!myRead || new Date(myRead.last_read_message_created_at) < new Date(latestIncomingMsg.created_at));

        const latestEnq = c.code_finder_enquiries?.sort((a,b) => new Date(b.created_at) - new Date(a.created_at))[0];
        const latestEnqDate = latestEnq ? new Date(latestEnq.created_at).getTime() : 0;
        const lastInteraction = Math.max(latestMsgDate, latestEnqDate);

        return {
          ...c,
          pendingCount,
          hasUnreadChat,
          lastInteraction
        };
      }).sort((a,b) => {
        if (a.hasUnreadChat && !b.hasUnreadChat) return -1;
        if (!a.hasUnreadChat && b.hasUnreadChat) return 1;
        return b.lastInteraction - a.lastInteraction;
      });
      
      setCustomers(formatted);
    } catch (err) {
      setError(err.message);
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    setPage(1); // Reset page on tab change
    if (activeTab === 'PENDING') fetchPending();
    else fetchCustomers();
  }, [activeTab]);

  const handleRealtimeUpdate = useCallback(() => {
    if (activeTab === 'PENDING') fetchPending();
    else fetchCustomers();
  }, [activeTab]);

  useEnquirySubscription(handleRealtimeUpdate);

  const filteredEnquiries = enquiries.filter(e => 
    e.enquiry_number?.toString().includes(searchTerm) ||
    e.code_finder_users?.client_name?.toLowerCase().includes(searchTerm.toLowerCase())
  );
  const paginatedEnquiries = filteredEnquiries.slice((page - 1) * itemsPerPage, page * itemsPerPage);

  const filteredCustomers = customers.filter(c => 
    c.client_name?.toLowerCase().includes(searchTerm.toLowerCase()) ||
    c.username?.toLowerCase().includes(searchTerm.toLowerCase()) ||
    c.customer_prefix?.toLowerCase().includes(searchTerm.toLowerCase()) ||
    c.laminea_code_groups?.name?.toLowerCase().includes(searchTerm.toLowerCase())
  );
  const paginatedCustomers = filteredCustomers.slice((page - 1) * itemsPerPage, page * itemsPerPage);

  const [showCreateModal, setShowCreateModal] = useState(false);
  const [createForm, setCreateForm] = useState({
    username: '',
    password: '',
    client_name: '',
    contact_person: '',
    mobile: '',
    code_group_id: '',
    customer_prefix: ''
  });
  const [createLoading, setCreateLoading] = useState(false);
  const [createError, setCreateError] = useState(null);
  
  // Edit logic
  const [editUser, setEditUser] = useState(null);
  const [editForm, setEditForm] = useState({
    client_name: '',
    contact_person: '',
    mobile: '',
    code_group_id: '',
    customer_prefix: ''
  });
  const [editLoading, setEditLoading] = useState(false);
  
  // New linking fields
  const [lamineaClients, setLamineaClients] = useState([]);
  const [linkMode, setLinkMode] = useState('CREATE_NEW'); // CREATE_NEW, LINK_EXISTING
  const [selectedExistingClientId, setSelectedExistingClientId] = useState('');
  const [clientSearch, setClientSearch] = useState('');

  useEffect(() => {
    if (showCreateModal) {
      fetchCodeGroups();
      // Default to first active group if not selected yet
      const defaultGrp = codeGroups.find(g => g.is_active) || codeGroups[0];
      if (defaultGrp && !createForm.code_group_id) {
        setCreateForm(prev => ({ ...prev, code_group_id: defaultGrp.id }));
      }
      // Fetch clients for dropdown
      fetchAll(() => supabase.from('clients').select('id, name, mobile').eq('platform', 'laminea').order('name').order('id'))
        .then(setLamineaClients)
        .catch(console.error);
    }
  }, [showCreateModal]);

  const handleToggleStatus = async (e, customer) => {
    e.stopPropagation();
    const actionStr = customer.is_active ? 'disable' : 'enable';
    if (!window.confirm(`Are you sure you want to ${actionStr} this customer account?`)) return;
    try {
      if (customer.code_group_id && customer.customer_prefix) {
        const { error: rpcErr } = await supabase.rpc('update_code_finder_customer_settings', {
          p_cf_user_id: customer.id,
          p_code_group_id: customer.code_group_id,
          p_customer_prefix: customer.customer_prefix,
          p_is_active: !customer.is_active
        });
        if (rpcErr) throw rpcErr;
      } else {
        const { data: { session } } = await supabase.auth.getSession();
        const res = await fetch(`${import.meta.env.VITE_SUPABASE_URL}/functions/v1/staff-manage-account`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json', 'Authorization': `Bearer ${session.access_token}` },
          body: JSON.stringify({ action: 'UPDATE', user_id: customer.id, is_active: !customer.is_active })
        });
        if (!res.ok) {
          const errText = await res.text();
          let errMsg = 'Failed to update status';
          try { errMsg = JSON.parse(errText).error || errMsg; } catch { if (errText) errMsg = errText; }
          throw new Error(errMsg);
        }
      }
      if (activeTab === 'CUSTOMERS') fetchCustomers();
    } catch (err) { alert(err.message); }
  };

  const handleRemoveCustomer = async (e, customerId) => {
    e.stopPropagation();
    if (!window.confirm('Are you absolutely sure you want to permanently remove this customer and all their data? This cannot be undone!')) return;
    try {
      const { data: { session } } = await supabase.auth.getSession();
      const res = await fetch(`${import.meta.env.VITE_SUPABASE_URL}/functions/v1/staff-manage-account`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'Authorization': `Bearer ${session.access_token}` },
        body: JSON.stringify({ action: 'DELETE', user_id: customerId })
      });
      if (!res.ok) {
        const errText = await res.text();
        let errMsg = 'Failed to delete customer';
        try { errMsg = JSON.parse(errText).error || errMsg; } catch { if (errText) errMsg = errText; }
        throw new Error(errMsg);
      }
      if (activeTab === 'CUSTOMERS') fetchCustomers();
    } catch (err) { alert(err.message); }
  };

  const handleEditSubmit = async (e) => {
    e.preventDefault();
    const normPrefix = (editForm.customer_prefix || '').trim().replace(/\s+/g, '').toUpperCase();
    if (!editForm.code_group_id) {
      alert('Please select an Alternative-Code Group.');
      return;
    }
    if (!normPrefix || !/^[A-Z0-9]{1,10}$/.test(normPrefix)) {
      alert('Customer Prefix / Initials is required (1–10 letters or numbers, e.g. NJ).');
      return;
    }

    setEditLoading(true);
    try {
      const { error: rpcErr } = await supabase.rpc('update_code_finder_customer_settings', {
        p_cf_user_id: editUser.id,
        p_code_group_id: editForm.code_group_id,
        p_customer_prefix: normPrefix,
        p_client_name: editForm.client_name.trim(),
        p_contact_person: editForm.contact_person ? editForm.contact_person.trim() : '',
        p_mobile: editForm.mobile ? editForm.mobile.trim() : ''
      });
      if (rpcErr) throw rpcErr;

      setEditUser(null);
      if (activeTab === 'CUSTOMERS') fetchCustomers();
    } catch (err) {
      alert(err.message);
    } finally {
      setEditLoading(false);
    }
  };

  const handleCreateSubmit = async (e) => {
    e.preventDefault();
    const normPrefix = (createForm.customer_prefix || '').trim().replace(/\s+/g, '').toUpperCase();
    const normUsername = (createForm.username || '').trim().replace(/\s+/g, '').toUpperCase();
    if (!createForm.code_group_id) {
      setCreateError('Please select an Alternative-Code Group.');
      return;
    }
    if (!normPrefix || !/^[A-Z0-9]{1,10}$/.test(normPrefix)) {
      setCreateError('Customer Prefix / Initials is required (1–10 letters or numbers, e.g. NJ).');
      return;
    }
    if (linkMode === 'LINK_EXISTING' && !selectedExistingClientId) {
      setCreateError('Please select an existing client to link.');
      return;
    }
    
    setCreateLoading(true);
    setCreateError(null);
    try {
      // Pre-validate username and prefix uniqueness before invoking the Edge Function
      const [{ data: existingUsernameUser }, { data: existingPrefixUser }] = await Promise.all([
        supabase
          .from('code_finder_users')
          .select('id, client_name')
          .eq('normalized_username', normUsername)
          .maybeSingle(),
        supabase
          .from('code_finder_users')
          .select('id, client_name')
          .eq('normalized_prefix', normPrefix)
          .maybeSingle()
      ]);

      if (existingUsernameUser) {
        throw new Error(`Username "${createForm.username.trim()}" is already used by ${existingUsernameUser.client_name}.`);
      }
      if (existingPrefixUser) {
        throw new Error(`Customer prefix "${normPrefix}" is already assigned to ${existingPrefixUser.client_name}.`);
      }

      if (linkMode === 'CREATE_NEW') {
        const normClientName = (createForm.client_name || '').trim().replace(/\s+/g, ' ').toUpperCase();
        const normMobile = (createForm.mobile || '').replace(/\s+/g, '');
        const matchingClient = lamineaClients.find(
          c =>
            (c.name || '').trim().replace(/\s+/g, ' ').toUpperCase() === normClientName &&
            (c.mobile || '').replace(/\s+/g, '') === normMobile
        );
        if (matchingClient) {
          throw new Error(
            `A Laminea client named "${matchingClient.name}" already exists. Select "Link an existing Laminea client" instead.`
          );
        }
      }

      const { data: { session } } = await supabase.auth.getSession();
      const res = await fetch(`${import.meta.env.VITE_SUPABASE_URL}/functions/v1/staff-manage-account`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'Authorization': `Bearer ${session.access_token}`
        },
        body: JSON.stringify({
          action: 'CREATE',
          ...createForm,
          customer_prefix: normPrefix,
          create_new_client: linkMode === 'CREATE_NEW',
          link_existing_client_id: linkMode === 'LINK_EXISTING' ? selectedExistingClientId : null
        })
      });

      const resText = await res.text();
      let resData = {};
      try {
        resData = resText ? JSON.parse(resText) : {};
      } catch {
        if (!res.ok) throw new Error(resText || 'Failed to create user');
      }

      if (!res.ok) {
        throw new Error(resData.error || resData.message || resText || 'Failed to create user');
      }

      // Ensure code_group_id and customer_prefix are persisted via RPC even if the remote
      // Edge Function is running an older deployment that did not set them on INSERT.
      const targetUserId = resData.cf_user_id || resData.user_id;
      if (targetUserId) {
        const { error: settingsErr } = await supabase.rpc('update_code_finder_customer_settings', {
          p_cf_user_id: targetUserId,
          p_code_group_id: createForm.code_group_id,
          p_customer_prefix: normPrefix,
          p_client_name: createForm.client_name.trim(),
          p_contact_person: createForm.contact_person ? createForm.contact_person.trim() : '',
          p_mobile: createForm.mobile ? createForm.mobile.trim() : ''
        });
        if (settingsErr) throw settingsErr;
      }

      setShowCreateModal(false);
      setCreateForm({
        username: '',
        password: '',
        client_name: '',
        contact_person: '',
        mobile: '',
        code_group_id: '',
        customer_prefix: ''
      });
      setLinkMode('CREATE_NEW');
      setSelectedExistingClientId('');
      setClientSearch('');
      if (activeTab === 'CUSTOMERS') fetchCustomers();
    } catch (err) {
      setCreateError(err.message || 'Failed to create user');
    } finally {
      setCreateLoading(false);
    }
  };

  if (!isStaff) return <div style={{ padding: '2rem', textAlign: 'center', color: 'red' }}>Unauthorized access.</div>;

  return (
    <div className="app-container">
      {/* Edit Modal */}
      {editUser && (
        <div style={{ position: 'fixed', top: 0, left: 0, right: 0, bottom: 0, background: 'rgba(0,0,0,0.5)', zIndex: 1000, display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
          <div className="card" style={{ width: '100%', maxWidth: '440px', margin: '20px', maxHeight: '90vh', overflowY: 'auto' }}>
            <h3 style={{ fontSize: '18px', fontWeight: 'bold', marginBottom: '16px' }}>Edit Customer Account</h3>
            <form onSubmit={handleEditSubmit}>
              <div className="field">
                <label>Company/Client Name *</label>
                <input required type="text" value={editForm.client_name} onChange={e => setEditForm({...editForm, client_name: e.target.value})} />
              </div>
              <div className="field">
                <label>Alternative-Code Group *</label>
                <select
                  required
                  value={editForm.code_group_id}
                  onChange={e => setEditForm({ ...editForm, code_group_id: e.target.value })}
                  className="input"
                  style={{ width: '100%', padding: '8px' }}
                >
                  <option value="">-- Select Group --</option>
                  {codeGroups
                    .filter(g => g.is_active || g.id === editForm.code_group_id)
                    .map(g => (
                      <option key={g.id} value={g.id}>
                        {g.name} {!g.is_active ? '(Inactive)' : ''}
                      </option>
                    ))}
                </select>
              </div>
              <div className="field">
                <label>Customer Prefix / Initials * (Unique, e.g. NJ)</label>
                <input
                  required
                  type="text"
                  maxLength={10}
                  placeholder="e.g. NJ"
                  value={editForm.customer_prefix}
                  onChange={e =>
                    setEditForm({
                      ...editForm,
                      customer_prefix: e.target.value.replace(/[^a-zA-Z0-9]/g, '').toUpperCase()
                    })
                  }
                />
                <span style={{ fontSize: '11px', color: 'var(--text-muted)' }}>
                  Staff sees prefixed codes like <strong>{(editForm.customer_prefix || 'NJ')}01SMT</strong> while customer sees <strong>01 SMT</strong>.
                </span>
              </div>
              <div className="field">
                <label>Contact Person</label>
                <input type="text" value={editForm.contact_person} onChange={e => setEditForm({...editForm, contact_person: e.target.value})} />
              </div>
              <div className="field">
                <label>Mobile Number</label>
                <input type="text" value={editForm.mobile} onChange={e => setEditForm({...editForm, mobile: e.target.value})} />
              </div>
              <div style={{ display: 'flex', gap: '8px', marginTop: '24px' }}>
                <button type="button" onClick={() => setEditUser(null)} className="btn btn-secondary" style={{ flex: 1 }}>Cancel</button>
                <button type="submit" disabled={editLoading} className="btn btn-primary" style={{ flex: 1 }}>{editLoading ? 'Saving...' : 'Save Changes'}</button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Create Modal */}
      {showCreateModal && (
        <div style={{ position: 'fixed', top: 0, left: 0, right: 0, bottom: 0, background: 'rgba(0,0,0,0.5)', zIndex: 1000, display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
          <div className="card" style={{ width: '100%', maxWidth: '440px', margin: '20px', maxHeight: '90vh', overflowY: 'auto' }}>
            <h3 style={{ fontSize: '18px', fontWeight: 'bold', marginBottom: '16px' }}>Create Code Finder User</h3>
            {createError && <div style={{ background: '#fee2e2', color: '#b91c1c', padding: '8px', borderRadius: '4px', marginBottom: '12px', fontSize: '14px' }}>{createError}</div>}
            <form onSubmit={handleCreateSubmit}>
              <div className="field">
                <label>Company/Client Name *</label>
                <input required type="text" value={createForm.client_name} onChange={e => setCreateForm({...createForm, client_name: e.target.value})} />
              </div>
              <div className="field">
                <label>Username (Login ID) *</label>
                <input required type="text" value={createForm.username} onChange={e => setCreateForm({...createForm, username: e.target.value.toLowerCase().replace(/[^a-z0-9_.]/g, '')})} />
              </div>
              <div className="field">
                <label>Temporary Password *</label>
                <input required type="text" value={createForm.password} onChange={e => setCreateForm({...createForm, password: e.target.value})} />
              </div>
              <div className="field">
                <label>Alternative-Code Group *</label>
                <select
                  required
                  value={createForm.code_group_id}
                  onChange={e => setCreateForm({ ...createForm, code_group_id: e.target.value })}
                  className="input"
                  style={{ width: '100%', padding: '8px' }}
                >
                  <option value="">-- Select Group --</option>
                  {codeGroups
                    .filter(g => g.is_active)
                    .map(g => (
                      <option key={g.id} value={g.id}>
                        {g.name}
                      </option>
                    ))}
                </select>
              </div>
              <div className="field">
                <label>Customer Prefix / Initials * (Unique, e.g. NJ)</label>
                <input
                  required
                  type="text"
                  maxLength={10}
                  placeholder="e.g. NJ"
                  value={createForm.customer_prefix}
                  onChange={e =>
                    setCreateForm({
                      ...createForm,
                      customer_prefix: e.target.value.replace(/[^a-zA-Z0-9]/g, '').toUpperCase()
                    })
                  }
                />
                <span style={{ fontSize: '11px', color: 'var(--text-muted)' }}>
                  1–10 uppercase letters/numbers. Staff sees <strong>{(createForm.customer_prefix || 'NJ')}01SMT</strong> when customer searches <strong>01 SMT</strong>.
                </span>
              </div>
              <div className="field">
                <label>Contact Person</label>
                <input type="text" value={createForm.contact_person} onChange={e => setCreateForm({...createForm, contact_person: e.target.value})} />
              </div>
              <div className="field">
                <label>Mobile Number</label>
                <input type="text" value={createForm.mobile} onChange={e => setCreateForm({...createForm, mobile: e.target.value})} />
              </div>

              <div style={{ background: '#f8fafc', padding: '12px', borderRadius: '8px', marginTop: '16px', border: '1px solid #e2e8f0' }}>
                <label style={{ display: 'block', fontWeight: 'bold', marginBottom: '8px' }}>Laminea Client Link</label>
                <div style={{ display: 'flex', gap: '16px', marginBottom: '12px' }}>
                  <label style={{ display: 'flex', alignItems: 'center', gap: '4px', cursor: 'pointer' }}>
                    <input type="radio" name="linkMode" checked={linkMode === 'CREATE_NEW'} onChange={() => setLinkMode('CREATE_NEW')} />
                    <span style={{ fontSize: '14px' }}>Automatically create a new Laminea client</span>
                  </label>
                </div>
                <div style={{ display: 'flex', gap: '16px', marginBottom: '8px' }}>
                  <label style={{ display: 'flex', alignItems: 'center', gap: '4px', cursor: 'pointer' }}>
                    <input type="radio" name="linkMode" checked={linkMode === 'LINK_EXISTING'} onChange={() => setLinkMode('LINK_EXISTING')} />
                    <span style={{ fontSize: '14px' }}>Link an existing Laminea client</span>
                  </label>
                </div>
                
                {linkMode === 'LINK_EXISTING' && (
                  <div style={{ marginTop: '8px', paddingLeft: '24px' }}>
                    <input 
                      type="text" 
                      placeholder="Search clients..." 
                      className="input" 
                      style={{ width: '100%', marginBottom: '8px', padding: '6px' }}
                      value={clientSearch}
                      onChange={e => {
                        setClientSearch(e.target.value);
                        if (e.target.value && !selectedExistingClientId) {
                           const found = lamineaClients.find(c => c.name.toLowerCase().includes(e.target.value.toLowerCase()));
                           if (found) setSelectedExistingClientId(found.id);
                        }
                      }}
                    />
                    <select 
                      value={selectedExistingClientId} 
                      onChange={e => setSelectedExistingClientId(e.target.value)} 
                      className="input" 
                      style={{ width: '100%', padding: '6px' }}
                    >
                      <option value="">-- Select Client --</option>
                      {rankByMatch(lamineaClients
                        .filter(c => c.name.toLowerCase().includes(clientSearch.toLowerCase()) || (c.mobile && c.mobile.includes(clientSearch))), clientSearch, c => [c.name, c.mobile])
                        .slice(0, 30)
                        .map(c => (
                        <option key={c.id} value={c.id}>{c.name} {c.mobile ? `(${c.mobile})` : ''}</option>
                      ))}
                    </select>
                  </div>
                )}
              </div>

              {createError && (
                <div style={{ background: '#fee2e2', color: '#b91c1c', padding: '10px', borderRadius: '6px', marginTop: '12px', fontSize: '13px', fontWeight: 500 }}>
                  {createError}
                </div>
              )}

              <div style={{ display: 'flex', gap: '8px', marginTop: '16px' }}>
                <button type="submit" disabled={createLoading} className="btn btn-primary" style={{ flex: 1 }}>{createLoading ? 'Creating...' : 'Create User'}</button>
                <button type="button" onClick={() => setShowCreateModal(false)} className="btn btn-secondary" style={{ flex: 1 }}>Cancel</button>
              </div>
            </form>
          </div>
        </div>
      )}

      <div className="top-nav" style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
        <span className="nav-title" style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
          <button onClick={() => navigate('/')} style={{ background: 'none', border: 'none', color: '#fff', fontSize: '20px', cursor: 'pointer' }}>←</button>
          Customer Enquiries
        </span>
        
        {isSupported && (
          <button 
            onClick={isSubscribed ? unsubscribe : subscribe}
            disabled={pushLoading}
            style={{
              padding: '6px 12px',
              borderRadius: '4px',
              border: '1px solid #fff',
              background: isSubscribed ? '#fff' : 'transparent',
              color: isSubscribed ? 'var(--accent)' : '#fff',
              cursor: 'pointer',
              fontSize: '12px',
              fontWeight: 'bold'
            }}
          >
            {pushLoading ? 'Loading...' : isSubscribed ? 'Disable Notifications' : 'Enable Notifications'}
          </button>
        )}
      </div>

      <div className="page">
        <div style={{ display: 'flex', alignItems: 'center', borderBottom: '1px solid var(--border-light)', marginBottom: '16px' }}>
          <div style={{ display: 'flex', flex: 1 }}>
            <button
              style={{
                flex: 1, padding: '12px', background: 'none', border: 'none', cursor: 'pointer',
                borderBottom: activeTab === 'PENDING' ? '3px solid var(--accent)' : '3px solid transparent',
                fontWeight: activeTab === 'PENDING' ? 'bold' : 'normal',
                color: activeTab === 'PENDING' ? 'var(--accent)' : 'var(--text-muted)'
              }}
              onClick={() => setActiveTab('PENDING')}
            >
              Pending Enquiries
            </button>
            <button
              style={{
                flex: 1, padding: '12px', background: 'none', border: 'none', cursor: 'pointer',
                borderBottom: activeTab === 'CUSTOMERS' ? '3px solid var(--accent)' : '3px solid transparent',
                fontWeight: activeTab === 'CUSTOMERS' ? 'bold' : 'normal',
                color: activeTab === 'CUSTOMERS' ? 'var(--accent)' : 'var(--text-muted)'
              }}
              onClick={() => setActiveTab('CUSTOMERS')}
            >
              Customers
            </button>
          </div>
          {isStaff && (
            <button 
              onClick={() => setShowCreateModal(true)}
              className="btn btn-sm btn-primary"
              style={{ marginLeft: '12px' }}
            >
              + Create User
            </button>
          )}
        </div>

        <div style={{ display: 'flex', gap: '8px', marginBottom: '16px' }}>
          <input
            type="text"
            className="input"
            style={{ flex: 1, padding: '8px' }}
            placeholder="Search by customer, username, prefix, or group..."
            value={searchTerm}
            onChange={e => { setSearchTerm(e.target.value); setPage(1); }}
          />
        </div>

        {error && <div style={{ background: '#fee2e2', color: '#b91c1c', padding: '12px', borderRadius: '4px', marginBottom: '16px' }}>{error}</div>}

        {loading ? (
          <div style={{ textAlign: 'center', padding: '40px', color: 'var(--text-muted)' }}>Loading...</div>
        ) : activeTab === 'PENDING' ? (
          <div>
            {paginatedEnquiries.map((enquiry) => (
              <div 
                key={enquiry.id}
                className="card"
                onClick={() => {
                  const customerId = enquiry.code_finder_user_id || enquiry.code_finder_users?.id;
                  if (!customerId) {
                    setError('Customer account is not linked to this enquiry.');
                    return;
                  }
                  navigate(`/${activePlatform}/customer-enquiries/${customerId}`);
                }}
                style={{ cursor: 'pointer', borderLeft: enquiry.isUnread ? '4px solid var(--accent)' : '4px solid transparent' }}
              >
                <div style={{ display: 'flex', justifyContent: 'space-between', marginBottom: '8px' }}>
                  <div style={{ fontWeight: 'bold', fontSize: '16px', color: enquiry.isUnread ? 'var(--accent)' : 'var(--text)' }}>
                    {enquiry.code_finder_users?.client_name || 'Unknown Client'}
                  </div>
                  <div style={{ fontSize: '12px', padding: '2px 8px', background: '#fef3c7', color: '#92400e', borderRadius: '12px', fontWeight: 'bold' }}>
                    {enquiry.status.replace(/_/g, ' ')}
                  </div>
                </div>
                <div style={{ display: 'flex', justifyContent: 'space-between', color: 'var(--text-muted)', fontSize: '13px' }}>
                  <div>Enquiry #{enquiry.enquiry_number} • {enquiry.code_finder_enquiry_items?.length} items</div>
                  <div>{format(new Date(enquiry.created_at), 'MMM d, h:mm a')}</div>
                </div>
              </div>
            ))}
            {paginatedEnquiries.length === 0 && (
              <div style={{ textAlign: 'center', padding: '40px', color: 'var(--text-muted)' }}>No pending enquiries found.</div>
            )}
            {filteredEnquiries.length > itemsPerPage && (
              <div style={{ display: 'flex', justifyContent: 'center', gap: '16px', marginTop: '16px' }}>
                <button disabled={page === 1} onClick={() => setPage(p => p - 1)} className="btn btn-secondary">Prev</button>
                <span>Page {page} of {Math.ceil(filteredEnquiries.length / itemsPerPage)}</span>
                <button disabled={page >= Math.ceil(filteredEnquiries.length / itemsPerPage)} onClick={() => setPage(p => p + 1)} className="btn btn-secondary">Next</button>
              </div>
            )}
          </div>
        ) : (
          <div>
            {paginatedCustomers.map((customer) => (
              <div 
                key={customer.id} 
                className="card"
                onClick={() => navigate(`/${activePlatform}/customer-enquiries/${customer.id}`)}
                style={{ cursor: 'pointer', border: customer.hasUnreadChat ? '2px solid #ef4444' : '1px solid var(--border-light)' }}
              >
                <div style={{ display: 'flex', justifyContent: 'space-between', marginBottom: '4px' }}>
                  <div style={{ fontWeight: 'bold', fontSize: '16px' }}>{customer.client_name}</div>
                  <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                    {customer.lastInteraction > 0 && (
                      <span style={{ fontSize: '12px', color: 'var(--text-muted)' }}>
                        {format(new Date(customer.lastInteraction), 'MMM d, h:mm a')}
                      </span>
                    )}
                    {customer.hasUnreadChat && (
                      <div style={{ width: '10px', height: '10px', background: '#ef4444', borderRadius: '50%' }}></div>
                    )}
                  </div>
                </div>
                <div style={{ color: 'var(--text-muted)', fontSize: '14px', marginBottom: '8px' }}>
                  @{customer.username} {customer.mobile && `• ${customer.mobile}`}
                </div>
                <div style={{ display: 'flex', gap: '8px', flexWrap: 'wrap', alignItems: 'center' }}>
                  <span style={{ fontSize: '12px', padding: '2px 8px', background: '#eff6ff', color: '#1d4ed8', borderRadius: '4px', fontWeight: 600 }}>
                    Group: {customer.laminea_code_groups?.name || 'Unassigned'}
                  </span>
                  <span style={{ fontSize: '12px', padding: '2px 8px', background: '#f0fdf4', color: '#166534', borderRadius: '4px', fontWeight: 700, fontFamily: 'monospace' }}>
                    Prefix: {customer.customer_prefix || 'Not Set'}
                  </span>
                  {customer.pendingCount > 0 && (
                    <span style={{ fontSize: '12px', padding: '2px 8px', background: '#fef3c7', color: '#92400e', borderRadius: '4px' }}>
                      {customer.pendingCount} Pending Enquiries
                    </span>
                  )}
                  {!customer.is_active && (
                    <span style={{ fontSize: '12px', padding: '2px 8px', background: '#fee2e2', color: '#b91c1c', borderRadius: '4px' }}>
                      Inactive Account
                    </span>
                  )}
                  {isStaff && (
                    <div style={{ marginLeft: 'auto', display: 'flex', gap: '4px' }}>
                      <button 
                        onClick={(e) => {
                          e.stopPropagation();
                          fetchCodeGroups();
                          setEditUser(customer);
                          setEditForm({
                            client_name: customer.client_name || '',
                            contact_person: customer.contact_person || '',
                            mobile: customer.mobile || '',
                            code_group_id: customer.code_group_id || (codeGroups.find(g => g.is_active)?.id || ''),
                            customer_prefix: customer.customer_prefix || ''
                          });
                        }} 
                        className="btn btn-sm btn-secondary" style={{ fontSize: '11px', padding: '2px 6px' }}>Edit</button>
                      <button onClick={(e) => handleToggleStatus(e, customer)} className="btn btn-sm btn-secondary" style={{ fontSize: '11px', padding: '2px 6px' }}>{customer.is_active ? 'Disable' : 'Enable'}</button>
                      {role === 'ADMIN' && (
                        <button onClick={(e) => handleRemoveCustomer(e, customer.id)} className="btn btn-sm btn-danger" style={{ fontSize: '11px', padding: '2px 6px' }}>Remove</button>
                      )}
                    </div>
                  )}
                </div>
              </div>
            ))}
            {paginatedCustomers.length === 0 && (
              <div style={{ textAlign: 'center', padding: '40px', color: 'var(--text-muted)' }}>No customers found.</div>
            )}
            {filteredCustomers.length > itemsPerPage && (
              <div style={{ display: 'flex', justifyContent: 'center', gap: '16px', marginTop: '16px' }}>
                <button disabled={page === 1} onClick={() => setPage(p => p - 1)} className="btn btn-secondary">Prev</button>
                <span>Page {page} of {Math.ceil(filteredCustomers.length / itemsPerPage)}</span>
                <button disabled={page >= Math.ceil(filteredCustomers.length / itemsPerPage)} onClick={() => setPage(p => p + 1)} className="btn btn-secondary">Next</button>
              </div>
            )}
          </div>
        )}
      </div>
    </div>
  );
}
